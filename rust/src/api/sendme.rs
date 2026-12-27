//! Core Iroh-based P2P file sharing implementation.
//!
//! Provides asynchronous routines for importing local files/directories into an Iroh
//! blob store, serving them over QUIC/Relay tickets, and downloading/exporting
//! received collections to target destinations.

use std::collections::HashSet;
use std::path::{Component, Path, PathBuf};
use std::str::FromStr;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, LazyLock};
use std::time::{Duration, Instant};

use futures::StreamExt;
use iroh::endpoint::Connection;
use iroh::protocol::{AcceptError, ProtocolHandler, Router};
use iroh::Endpoint;
use iroh::RelayMode;
use iroh_blobs::api::blobs::{AddPathOptions, AddProgressItem, ImportMode};
use iroh_blobs::api::remote::GetProgressItem;
use iroh_blobs::api::TempTag;
use iroh_blobs::format::collection::Collection;
use iroh_blobs::protocol::ALPN;
use iroh_blobs::store::fs::FsStore;
use iroh_blobs::ticket::BlobTicket;
use iroh_blobs::BlobFormat;
use parking_lot::Mutex;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::{oneshot, watch};
use tracing::{debug, error, info, warn};

use crate::frb_generated::StreamSink;

/// Minimum spacing between intermediate download/export progress events sent to Dart.
const PROGRESS_REPORT_INTERVAL: Duration = Duration::from_millis(100);
/// Buffer size used when exporting blobs to disk so large single files emit smooth progress.
const EXPORT_BUFFER_SIZE: usize = 256 * 1024;

// ─── Progress Enums ──────────────────────────────────────────────

/// Progress events emitted during the send (serving) lifecycle.
#[derive(Debug, Clone, PartialEq)]
pub enum SendProgress {
    /// Incremental progress when hashing and importing a file into the local blob store.
    Importing {
        file_name: String,
        bytes_done: u64,
        bytes_total: u64,
    },
    /// All files have been imported and packed into an Iroh collection.
    ImportDone { total_size: u64 },
    /// Binding the local QUIC endpoint and connecting to the relay network.
    StartingEndpoint,
    /// The ticket is ready and the node is actively serving blobs.
    Sharing { ticket: String },
    /// A fatal error occurred during the send workflow.
    Failed { error: String },
}

/// Whether the other phone has joined an active send session.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SendPeerState {
    /// No phone has connected yet; the share code is being waited on.
    Waiting,
    /// At least one phone is connected and pulling the files from this device.
    Connected,
    /// A phone connected, took the files and left; the code still serves new phones.
    Finished,
}

/// Progress events emitted during the receive (download) lifecycle.
#[derive(Debug, Clone, PartialEq)]
pub enum ReceiveProgress {
    /// Attempting to establish a connection to the peer via relay or direct QUIC.
    Connecting,
    /// Successfully established a QUIC connection with the remote peer.
    Connected,
    /// Retrieving the hash sequence and metadata for the collection.
    RetrievingMetadata,
    /// Downloading blob data over the network.
    Downloading {
        bytes_downloaded: u64,
        total_bytes: u64,
        percentage: f64,
    },
    /// All raw blob data has finished downloading into the local store.
    DownloadDone { total_bytes: u64 },
    /// Exporting a specific file from the blob store onto the filesystem.
    Exporting {
        file_name: String,
        bytes_exported: u64,
        bytes_total: u64,
    },
    /// The entire transfer and export operation has completed successfully.
    Finished {
        total_files: u64,
        total_bytes: u64,
        exported_paths: Vec<String>,
    },
    /// A fatal error or user cancellation occurred during the receive workflow.
    Failed { error: String },
}

// ─── Progress Reporter Traits ────────────────────────────────────

/// Trait abstracting progress reporting during file import and sending.
pub(crate) trait SendProgressReporter: Send + Sync + 'static {
    fn report(&self, progress: SendProgress);
}

impl SendProgressReporter for StreamSink<SendProgress> {
    fn report(&self, progress: SendProgress) {
        let _ = self.add(progress);
    }
}

/// Trait abstracting progress reporting during downloading and export.
pub(crate) trait ReceiveProgressReporter: Send + Sync + 'static {
    fn report(&self, progress: ReceiveProgress);
}

impl ReceiveProgressReporter for StreamSink<ReceiveProgress> {
    fn report(&self, progress: ReceiveProgress) {
        let _ = self.add(progress);
    }
}

// ─── Session State ───────────────────────────────────────────────

/// Internal state representing an active send session.
struct SendSession {
    seq: u64,
    router: Router,
    /// Retained to prevent Iroh blob garbage collection while sharing.
    #[allow(dead_code)]
    temp_tag: TempTag,
    blobs_data_dir: PathBuf,
}

/// Internal state representing an active receive session.
struct ReceiveSession {
    seq: u64,
    cancel_tx: oneshot::Sender<()>,
}

static ACTIVE_SEND: LazyLock<Mutex<Option<SendSession>>> = LazyLock::new(|| Mutex::new(None));
static SEND_START_LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
static RECEIVE_START_LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
static SEND_CANCEL: LazyLock<watch::Sender<u64>> = LazyLock::new(|| watch::channel(0).0);
static SEND_SEQ: AtomicU64 = AtomicU64::new(0);
static SEND_CANCELLED_UP_TO: AtomicU64 = AtomicU64::new(0);

static ACTIVE_RECEIVE: LazyLock<Mutex<Option<ReceiveSession>>> = LazyLock::new(|| Mutex::new(None));
static RECEIVE_CANCEL: LazyLock<watch::Sender<u64>> = LazyLock::new(|| watch::channel(0).0);
static RECV_SEQ: AtomicU64 = AtomicU64::new(0);
static RECV_CANCELLED_UP_TO: AtomicU64 = AtomicU64::new(0);

fn is_cancelled(rx: &watch::Receiver<u64>, seq: u64) -> bool {
    *rx.borrow() >= seq
}

async fn wait_cancelled(rx: &mut watch::Receiver<u64>, seq: u64) {
    loop {
        if *rx.borrow_and_update() >= seq {
            return;
        }
        if rx.changed().await.is_err() {
            return;
        }
    }
}

/// Peers currently connected to the active send session.
static ACTIVE_PEERS: AtomicU32 = AtomicU32::new(0);
/// Set once a peer has joined, so the UI can tell "waiting" from "finished".
static PEER_EVER_CONNECTED: AtomicBool = AtomicBool::new(false);

/// Wraps the blob-serving protocol so a peer joining or leaving the session is
/// visible to the rest of the app instead of only to iroh's own tracing.
#[derive(Debug, Clone)]
struct PeerWatch<H> {
    inner: Arc<H>,
}

impl<H> PeerWatch<H> {
    fn new(inner: H) -> Self {
        Self {
            inner: Arc::new(inner),
        }
    }
}

impl<H: ProtocolHandler> ProtocolHandler for PeerWatch<H> {
    async fn accept(&self, connection: Connection) -> Result<(), AcceptError> {
        let peers = ACTIVE_PEERS.fetch_add(1, Ordering::SeqCst) + 1;
        PEER_EVER_CONNECTED.store(true, Ordering::SeqCst);
        info!("[SEND] Peer connected, active peers: {}", peers);
        // `accept` returns once the connection is closed, whichever way it
        // ended, so this only says the peer has left — not that it kept the
        // files.
        let result = self.inner.accept(connection).await;
        let remaining = record_peer_left();
        info!("[SEND] Peer connection closed, active peers: {}", remaining);
        result
    }

    async fn shutdown(&self) {
        self.inner.shutdown().await;
    }
}

/// Drops one connected peer and returns the new count.
///
/// Connections can end at the same time, so the count is moved with a
/// compare-and-swap loop: a load/store pair lets two handlers both write
/// `count - 1` and leaves the count one too high.
fn record_peer_left() -> u32 {
    let mut active = ACTIVE_PEERS.load(Ordering::SeqCst);
    loop {
        let next = active.saturating_sub(1);
        match ACTIVE_PEERS.compare_exchange_weak(active, next, Ordering::SeqCst, Ordering::SeqCst) {
            Ok(_) => return next,
            Err(current) => active = current,
        }
    }
}

/// Whether the other phone has joined the send session that is running now.
#[flutter_rust_bridge::frb(sync)]
pub fn send_peer_state() -> SendPeerState {
    peer_state_from(
        ACTIVE_PEERS.load(Ordering::SeqCst),
        PEER_EVER_CONNECTED.load(Ordering::SeqCst),
    )
}

fn peer_state_from(active_peers: u32, ever_connected: bool) -> SendPeerState {
    if active_peers > 0 {
        SendPeerState::Connected
    } else if ever_connected {
        SendPeerState::Finished
    } else {
        SendPeerState::Waiting
    }
}

// ─── Public API ──────────────────────────────────────────────────

/// Start sharing one or more files or directories over Iroh P2P.
///
/// Streams [`SendProgress`] updates to Dart via `sink`.
pub async fn start_send(paths: Vec<String>, temp_dir: String, sink: StreamSink<SendProgress>) {
    if let Err(e) = start_send_inner(paths, temp_dir, &sink).await {
        let _ = sink.add(SendProgress::Failed {
            error: e.to_string(),
        });
    }
}

/// Stop an active send session, shutdown the router, and reclaim temporary blob storage.
pub fn stop_send() -> anyhow::Result<()> {
    stop_send_up_to(SEND_SEQ.load(Ordering::SeqCst));
    Ok(())
}

fn stop_send_up_to(up_to_seq: u64) {
    let session = {
        let mut guard = ACTIVE_SEND.lock();
        SEND_CANCELLED_UP_TO.fetch_max(up_to_seq, Ordering::SeqCst);
        SEND_CANCEL.send_if_modified(|cur| {
            if up_to_seq > *cur {
                *cur = up_to_seq;
                true
            } else {
                false
            }
        });
        if guard
            .as_ref()
            .is_some_and(|session| session.seq <= up_to_seq)
        {
            ACTIVE_PEERS.store(0, Ordering::SeqCst);
            PEER_EVER_CONNECTED.store(false, Ordering::SeqCst);
            guard.take()
        } else {
            None
        }
    };
    if let Some(session) = session {
        info!(
            "[SEND] Stopping active send session, cleaning up {}",
            session.blobs_data_dir.display()
        );
        let cleanup_fut = async move {
            let _ = session.router.shutdown().await;
            drop(session.temp_tag);
            let _ = tokio::fs::remove_dir_all(&session.blobs_data_dir).await;
            debug!("[SEND] Send session cleanup completed successfully");
        };

        if let Ok(handle) = tokio::runtime::Handle::try_current() {
            handle.spawn(cleanup_fut);
        } else {
            std::thread::spawn(move || {
                if let Ok(rt) = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                {
                    rt.block_on(cleanup_fut);
                }
            });
        }
    }
}

/// Start receiving (downloading) data using a Sendme ticket string.
///
/// Streams [`ReceiveProgress`] updates to Dart via `sink`.
pub async fn start_receive(
    ticket_str: String,
    temp_dir: String,
    destination_dir: String,
    sink: StreamSink<ReceiveProgress>,
) {
    if let Err(e) = start_receive_inner(ticket_str, temp_dir, destination_dir, &sink).await {
        let _ = sink.add(ReceiveProgress::Failed {
            error: e.to_string(),
        });
    }
}

/// Cancel an active receive session and abort in-flight transfers.
pub fn cancel_receive() -> anyhow::Result<()> {
    cancel_receive_up_to(RECV_SEQ.load(Ordering::SeqCst));
    Ok(())
}

fn cancel_receive_up_to(up_to_seq: u64) {
    let session = {
        let mut guard = ACTIVE_RECEIVE.lock();
        RECV_CANCELLED_UP_TO.fetch_max(up_to_seq, Ordering::SeqCst);
        RECEIVE_CANCEL.send_if_modified(|cur| {
            if up_to_seq > *cur {
                *cur = up_to_seq;
                true
            } else {
                false
            }
        });
        if guard
            .as_ref()
            .is_some_and(|session| session.seq <= up_to_seq)
        {
            guard.take()
        } else {
            None
        }
    };
    if let Some(session) = session {
        info!("[RECV] Cancelling active receive session");
        let _ = session.cancel_tx.send(());
    }
}

fn clear_active_receive(seq: u64) {
    let mut guard = ACTIVE_RECEIVE.lock();
    if guard.as_ref().is_some_and(|session| session.seq == seq) {
        *guard = None;
    }
}

// ─── Send Implementation ─────────────────────────────────────────

async fn start_send_inner(
    paths: Vec<String>,
    temp_dir_str: String,
    reporter: &impl SendProgressReporter,
) -> anyhow::Result<()> {
    info!("[SEND] start_send_inner called: {} path(s)", paths.len());

    // Cancel any earlier active or queued send before waiting on the start lock
    // so a replacement share does not block behind an earlier 30s relay wait.
    let seq = SEND_SEQ.fetch_add(1, Ordering::SeqCst) + 1;
    stop_send_up_to(seq - 1);
    let _start_guard = SEND_START_LOCK.lock().await;
    let mut cancelled = SEND_CANCEL.subscribe();
    if is_cancelled(&cancelled, seq) || SEND_CANCELLED_UP_TO.load(Ordering::SeqCst) >= seq {
        anyhow::bail!("Send operation cancelled by user");
    }
    ACTIVE_PEERS.store(0, Ordering::SeqCst);
    PEER_EVER_CONNECTED.store(false, Ordering::SeqCst);

    reporter.report(SendProgress::StartingEndpoint);

    if is_cancelled(&cancelled, seq) || SEND_CANCELLED_UP_TO.load(Ordering::SeqCst) >= seq {
        anyhow::bail!("Send operation cancelled by user");
    }

    // 2. Validate, canonicalize, deduplicate, and walk inputs off the async worker thread.
    anyhow::ensure!(
        !paths.is_empty(),
        "Select at least one file or folder to share"
    );
    let collect_cancel = cancelled.clone();
    let files = tokio::select! {
        biased;
        _ = wait_cancelled(&mut cancelled, seq) => anyhow::bail!("Send operation cancelled by user"),
        res = tokio::task::spawn_blocking(move || collect_files_for_import(paths, &collect_cancel, seq)) => {
            res.map_err(|e| anyhow::anyhow!("Failed to scan selected files: {e}"))??
        }
    };
    info!("[SEND] Total files collected for import: {}", files.len());

    // 3. Generate a fresh secret key and bind endpoint
    let secret_key = iroh::SecretKey::generate();
    info!("[SEND] Generated secret key, binding endpoint...");

    let bind_fut = Endpoint::builder(iroh::endpoint::presets::N0)
        .alpns(vec![ALPN.to_vec()])
        .secret_key(secret_key)
        .relay_mode(RelayMode::Default)
        .bind();
    let endpoint = tokio::select! {
        biased;
        _ = wait_cancelled(&mut cancelled, seq) => anyhow::bail!("Send operation cancelled by user"),
        res = bind_fut => match res {
            Ok(ep) => {
                info!("[SEND] Endpoint bound. ID: {}", ep.id());
                ep
            }
            Err(e) => {
                error!("[SEND] Failed to bind endpoint: {}", e);
                return Err(e.into());
            }
        }
    };

    // 4. Set up temporary blobs directory
    let suffix: [u8; 16] = rand::random();
    let blobs_data_dir =
        PathBuf::from(&temp_dir_str).join(format!(".sendme-send-{}", hex::encode(suffix)));

    if let Err(e) = tokio::fs::create_dir_all(&blobs_data_dir).await {
        error!(
            "[SEND] Failed to create blob directory {}: {}",
            blobs_data_dir.display(),
            e
        );
        endpoint.close().await;
        return Err(e.into());
    }
    info!("[SEND] Blob store dir: {}", blobs_data_dir.display());

    let store = tokio::select! {
        biased;
        _ = wait_cancelled(&mut cancelled, seq) => {
            endpoint.close().await;
            let _ = tokio::fs::remove_dir_all(&blobs_data_dir).await;
            anyhow::bail!("Send operation cancelled by user");
        }
        res = FsStore::load(&blobs_data_dir) => match res {
            Ok(s) => s,
            Err(e) => {
                error!("[SEND] FsStore::load failed: {}", e);
                endpoint.close().await;
                let _ = tokio::fs::remove_dir_all(&blobs_data_dir).await;
                return Err(e.into());
            }
        }
    };

    let blobs = iroh_blobs::BlobsProtocol::new(&store, None);

    // 5. Import all collected files into the blob store and build a HashSeq collection
    let imported = tokio::select! {
        biased;
        _ = wait_cancelled(&mut cancelled, seq) => Err(anyhow::anyhow!("Send operation cancelled by user")),
        result = import_with_progress(files, &store, reporter) => result,
    };
    let (temp_tag, size) = match imported {
        Ok(res) => res,
        Err(e) => {
            error!("[SEND] Import failed: {}", e);
            let _ = store.shutdown().await;
            endpoint.close().await;
            let _ = tokio::fs::remove_dir_all(&blobs_data_dir).await;
            return Err(e);
        }
    };
    info!(
        "[SEND] Import done. Hash={}, size={}",
        temp_tag.hash(),
        size
    );

    // 6. Set up the protocol router to serve blobs
    let router = Router::builder(endpoint)
        .accept(ALPN, PeerWatch::new(blobs))
        .spawn();
    info!("[SEND] Router spawned, waiting for relay online...");

    // 7. Wait for endpoint to come online (relay connection)
    let ep = router.endpoint().clone();
    let online = tokio::select! {
        biased;
        _ = wait_cancelled(&mut cancelled, seq) => {
            let _ = router.shutdown().await;
            drop(temp_tag);
            let _ = tokio::fs::remove_dir_all(&blobs_data_dir).await;
            anyhow::bail!("Send operation cancelled by user");
        }
        result = tokio::time::timeout(Duration::from_secs(30), ep.online()) => result,
    };
    match online {
        Ok(_) => info!("[SEND] Endpoint online (relay connected)"),
        Err(_) => warn!("[SEND] Timeout waiting for relay — using local addresses only"),
    }

    // 8. Generate share ticket
    let addr = router.endpoint().addr();
    info!("[SEND] Node addr: {:?}", addr);
    let hash = temp_tag.hash();
    let ticket = BlobTicket::new(addr, hash, BlobFormat::HashSeq);
    let ticket_str = ticket.to_string();
    info!("[SEND] Ticket generated: {}", ticket_str);

    // 9. Store session state
    let session = SendSession {
        seq,
        router,
        temp_tag,
        blobs_data_dir,
    };
    // Stop and activation share the same lock, so a stopped preparation cannot
    // publish a new session after stop_send has returned.
    let cancelled_before_activation = {
        let mut active = ACTIVE_SEND.lock();
        if is_cancelled(&cancelled, seq) || SEND_CANCELLED_UP_TO.load(Ordering::SeqCst) >= seq {
            Some(session)
        } else {
            *active = Some(session);
            None
        }
    };
    if let Some(session) = cancelled_before_activation {
        let _ = session.router.shutdown().await;
        drop(session.temp_tag);
        let _ = tokio::fs::remove_dir_all(session.blobs_data_dir).await;
        anyhow::bail!("Send operation cancelled by user");
    }

    reporter.report(SendProgress::Sharing { ticket: ticket_str });
    info!("[SEND] Sharing event emitted, session active");

    Ok(())
}

// ─── Receive Implementation ──────────────────────────────────────

async fn start_receive_inner(
    ticket_str: String,
    temp_dir_str: String,
    destination_dir_str: String,
    reporter: &impl ReceiveProgressReporter,
) -> anyhow::Result<()> {
    info!("[RECV] start_receive_inner called");

    // Cancellation precedes serialization so replacement requests interrupt the
    // previous transfer, but cannot race its store teardown or session clearing.
    let seq = RECV_SEQ.fetch_add(1, Ordering::SeqCst) + 1;
    cancel_receive_up_to(seq - 1);
    let _start_guard = RECEIVE_START_LOCK.lock().await;
    let mut cancelled = RECEIVE_CANCEL.subscribe();
    if is_cancelled(&cancelled, seq) || RECV_CANCELLED_UP_TO.load(Ordering::SeqCst) >= seq {
        reporter.report(ReceiveProgress::Failed {
            error: "Receive operation cancelled by user".to_string(),
        });
        return Ok(());
    }

    // 2. Parse the ticket (ignoring line wraps/spaces from messaging apps)
    let cleaned_ticket: String = ticket_str.split_whitespace().collect();
    let ticket = BlobTicket::from_str(&cleaned_ticket).map_err(|e| {
        error!("[RECV] Invalid ticket: {}", e);
        e
    })?;
    anyhow::ensure!(
        ticket.format() == BlobFormat::HashSeq,
        "Ticket must reference a collection"
    );
    let addr = ticket.addr().clone();
    info!(
        "[RECV] Ticket parsed. Hash={}, format={:?}",
        ticket.hash(),
        ticket.format()
    );
    info!(
        "[RECV] Peer addr: relay_urls={:?}, ip_addrs={:?}",
        ticket.addr().relay_urls().collect::<Vec<_>>(),
        ticket.addr().ip_addrs().collect::<Vec<_>>()
    );

    // 3. Create a cancellation channel and register session
    let (cancel_tx, mut cancel_rx) = oneshot::channel::<()>();
    {
        let mut guard = ACTIVE_RECEIVE.lock();
        if is_cancelled(&cancelled, seq) || RECV_CANCELLED_UP_TO.load(Ordering::SeqCst) >= seq {
            reporter.report(ReceiveProgress::Failed {
                error: "Receive operation cancelled by user".to_string(),
            });
            return Ok(());
        }
        *guard = Some(ReceiveSession { seq, cancel_tx });
    }

    reporter.report(ReceiveProgress::Connecting);

    // 4. Create receiver endpoint
    let secret_key = iroh::SecretKey::generate();
    let has_relay = ticket.addr().relay_urls().next().is_some();
    let has_direct = ticket.addr().ip_addrs().next().is_some();
    info!("[RECV] has_relay={}, has_direct={}", has_relay, has_direct);

    let mut builder = Endpoint::builder(iroh::endpoint::presets::N0)
        .alpns(vec![])
        .secret_key(secret_key)
        .relay_mode(RelayMode::Default);

    if !has_relay && !has_direct {
        warn!("[RECV] No relay/direct addresses — enabling DNS lookup");
        builder = builder.address_lookup(iroh::address_lookup::DnsAddressLookup::n0_dns());
    }

    let endpoint = tokio::select! {
        biased;
        _ = &mut cancel_rx => {
            clear_active_receive(seq);
            reporter.report(ReceiveProgress::Failed {
                error: "Receive operation cancelled by user".to_string(),
            });
            return Ok(());
        }
        _ = wait_cancelled(&mut cancelled, seq) => {
            clear_active_receive(seq);
            reporter.report(ReceiveProgress::Failed {
                error: "Receive operation cancelled by user".to_string(),
            });
            return Ok(());
        }
        res = builder.bind() => match res {
            Ok(ep) => ep,
            Err(e) => {
                error!("[RECV] Endpoint bind failed: {}", e);
                clear_active_receive(seq);
                return Err(e.into());
            }
        }
    };
    info!("[RECV] Receiver endpoint bound. ID: {}", endpoint.id());

    // 5. Set up temporary blob store
    let dir_name = format!(".sendme-recv-{}", hex::encode(rand::random::<[u8; 16]>()));
    let iroh_data_dir = PathBuf::from(&temp_dir_str).join(&dir_name);
    if let Err(e) = tokio::fs::create_dir_all(&iroh_data_dir).await {
        error!(
            "[RECV] Failed to create blob directory {}: {}",
            iroh_data_dir.display(),
            e
        );
        endpoint.close().await;
        clear_active_receive(seq);
        return Err(e.into());
    }
    info!("[RECV] Blob store dir: {}", iroh_data_dir.display());

    let db = tokio::select! {
        biased;
        _ = &mut cancel_rx => {
            endpoint.close().await;
            let _ = tokio::fs::remove_dir_all(&iroh_data_dir).await;
            clear_active_receive(seq);
            reporter.report(ReceiveProgress::Failed {
                error: "Receive operation cancelled by user".to_string(),
            });
            return Ok(());
        }
        _ = wait_cancelled(&mut cancelled, seq) => {
            endpoint.close().await;
            let _ = tokio::fs::remove_dir_all(&iroh_data_dir).await;
            clear_active_receive(seq);
            reporter.report(ReceiveProgress::Failed {
                error: "Receive operation cancelled by user".to_string(),
            });
            return Ok(());
        }
        res = FsStore::load(&iroh_data_dir) => match res {
            Ok(store) => store,
            Err(e) => {
                error!("[RECV] FsStore::load failed: {}", e);
                endpoint.close().await;
                let _ = tokio::fs::remove_dir_all(&iroh_data_dir).await;
                clear_active_receive(seq);
                return Err(e.into());
            }
        }
    };
    let db_clone = db.clone();

    // 6. Run the receive with cancellation support
    let receive_fut = async {
        let hash_and_format = ticket.hash_and_format();
        let local = db.remote().local(hash_and_format).await?;

        info!("[RECV] Connecting to sender at {:?}...", addr);
        let connection = endpoint
            .connect(addr, iroh_blobs::protocol::ALPN)
            .await
            .map_err(|e| {
                error!("[RECV] QUIC connect failed: {}", e);
                e
            })?;
        info!("[RECV] QUIC connection established!");
        reporter.report(ReceiveProgress::Connected);
        reporter.report(ReceiveProgress::RetrievingMetadata);

        info!("[RECV] Fetching hash sequence and sizes...");
        let (_hash_seq, sizes) = iroh_blobs::get::request::get_hash_seq_and_sizes(
            &connection,
            &hash_and_format.hash,
            1024 * 1024 * 32,
            None,
        )
        .await
        .map_err(|e| {
            error!("[RECV] get_hash_seq_and_sizes failed: {}", e);
            e
        })?;

        let total_size = sum_sizes(sizes.iter().copied())?;
        let payload_size = sum_sizes(sizes.iter().skip(1).copied())?;
        let total_files_hint = sizes.len().saturating_sub(1) as u64;
        info!(
            "[RECV] Metadata: {} files, total_size={}, payload_size={}",
            total_files_hint, total_size, payload_size
        );

        let get = db.remote().execute_get(connection, local.missing());
        let mut stream = get.stream();
        let mut finished_download = false;
        let mut last_pct = 0.0f64;
        let mut last_report = Instant::now() - PROGRESS_REPORT_INTERVAL;

        while let Some(item) = stream.next().await {
            match item {
                GetProgressItem::Progress(offset) => {
                    let (bytes_downloaded, pct) = download_progress_values(offset, total_size);
                    if pct >= last_pct + 5.0 || bytes_downloaded == total_size {
                        debug!(
                            "[RECV] Download progress: {:.1}% ({}/{})",
                            pct, bytes_downloaded, total_size
                        );
                        last_pct = pct;
                    }
                    if last_report.elapsed() >= PROGRESS_REPORT_INTERVAL
                        || bytes_downloaded == total_size
                    {
                        reporter.report(ReceiveProgress::Downloading {
                            bytes_downloaded,
                            total_bytes: total_size,
                            percentage: pct,
                        });
                        last_report = Instant::now();
                    }
                }
                GetProgressItem::Done(value) => {
                    info!("[RECV] Download done: {:?}", value);
                    finished_download = true;
                    break;
                }
                GetProgressItem::Error(cause) => {
                    error!("[RECV] Download stream error: {}", cause);
                    anyhow::bail!("Download error: {}", cause);
                }
            }
        }
        anyhow::ensure!(finished_download, "Download stream ended before completion");
        reporter.report(ReceiveProgress::DownloadDone {
            total_bytes: total_size,
        });

        info!("[RECV] Loading collection from store...");
        let collection = Collection::load(hash_and_format.hash, db.as_ref())
            .await
            .map_err(|e| {
                error!("[RECV] Collection::load failed: {}", e);
                e
            })?;
        info!("[RECV] Collection loaded: {} entries", collection.len());

        reporter.report(ReceiveProgress::Exporting {
            file_name: String::new(),
            bytes_exported: 0,
            bytes_total: payload_size,
        });

        info!("[RECV] Exporting to: {}", destination_dir_str);
        let total_files = collection.len() as u64;
        let export_total = payload_size;
        let (exported_paths, payload_size) = export_with_progress(
            &db,
            collection,
            &destination_dir_str,
            export_total,
            reporter,
        )
        .await
        .map_err(|e| {
            error!("[RECV] Export failed: {}", e);
            e
        })?;

        info!(
            "[RECV] Export complete! total_files={}, payload_size={}",
            total_files, payload_size
        );
        anyhow::Ok((total_files, payload_size, exported_paths))
    };

    let result = tokio::select! {
        biased;
        _ = &mut cancel_rx => {
            warn!("[RECV] Cancelled by user");
            endpoint.close().await;
            Err(anyhow::anyhow!("Receive operation cancelled by user"))
        }
        _ = wait_cancelled(&mut cancelled, seq) => {
            warn!("[RECV] Cancelled by user");
            endpoint.close().await;
            Err(anyhow::anyhow!("Receive operation cancelled by user"))
        }
        res = receive_fut => {
            endpoint.close().await;
            res
        }
    };

    // Teardown store and reclaim temporary directory
    let _ = db_clone.shutdown().await;
    drop(db_clone);
    let _ = tokio::fs::remove_dir_all(&iroh_data_dir).await;
    clear_active_receive(seq);

    match result {
        Ok((files, bytes, exported_paths)) => {
            reporter.report(ReceiveProgress::Finished {
                total_files: files,
                total_bytes: bytes,
                exported_paths,
            });
        }
        Err(e) => {
            error!("[RECV] Failed: {}", e);
            reporter.report(ReceiveProgress::Failed {
                error: e.to_string(),
            });
        }
    }

    Ok(())
}

// ─── Import Helpers ──────────────────────────────────────────────

/// Resolves selected file/directory paths into deduplicated `(collection_name, absolute_path, size)`
/// entries with collision-safe top-level names.
///
/// Runs synchronously so callers execute it via `tokio::task::spawn_blocking`.
fn collect_files_for_import(
    paths: Vec<String>,
    cancelled: &watch::Receiver<u64>,
    seq: u64,
) -> anyhow::Result<Vec<(String, PathBuf, u64)>> {
    let mut seen_files: HashSet<PathBuf> = HashSet::new();
    let mut seen_dirs: HashSet<PathBuf> = HashSet::new();
    let mut used_root_names: HashSet<String> = HashSet::new();
    let mut files = Vec::new();

    for raw_path in paths {
        if is_cancelled(cancelled, seq) || SEND_CANCELLED_UP_TO.load(Ordering::SeqCst) >= seq {
            anyhow::bail!("Send operation cancelled by user");
        }
        anyhow::ensure!(!raw_path.is_empty(), "Target path cannot be empty");
        let path = std::fs::canonicalize(&raw_path)?;
        anyhow::ensure!(path.parent().is_some(), "Cannot share root directory");
        let meta = std::fs::metadata(&path)?;

        if meta.is_file() {
            if !seen_files.insert(path.clone()) {
                continue;
            }
            let raw_name = path.file_name().and_then(|n| n.to_str()).ok_or_else(|| {
                anyhow::anyhow!("Invalid unicode file name in '{}'", path.display())
            })?;
            let validated = canonicalized_path_to_string(Path::new(raw_name), true)?;
            let name = allocate_unique_name(&mut used_root_names, &validated, false);
            info!(
                "[SEND] File collected: name='{}', path='{}', size={}",
                name,
                path.display(),
                meta.len()
            );
            files.push((name, path, meta.len()));
        } else if meta.is_dir() {
            if !seen_dirs.insert(path.clone()) {
                continue;
            }
            let raw_dir_name = path.file_name().and_then(|n| n.to_str()).ok_or_else(|| {
                anyhow::anyhow!("Invalid unicode folder name in '{}'", path.display())
            })?;
            let validated_dir = canonicalized_path_to_string(Path::new(raw_dir_name), true)?;
            let dir_name = allocate_unique_name(&mut used_root_names, &validated_dir, true);
            info!(
                "[SEND] Walking directory: {} as '{}'",
                path.display(),
                dir_name
            );

            let mut dir_has_file = false;
            for entry in walkdir::WalkDir::new(&path).follow_links(false) {
                if is_cancelled(cancelled, seq)
                    || SEND_CANCELLED_UP_TO.load(Ordering::SeqCst) >= seq
                {
                    anyhow::bail!("Send operation cancelled by user");
                }
                match entry {
                    Ok(e) => {
                        if e.file_type().is_file() {
                            let size = e.metadata().map(|m| m.len()).unwrap_or(0);
                            let entry_path = e.into_path();
                            if !seen_files.insert(entry_path.clone()) {
                                continue;
                            }
                            let relative = entry_path.strip_prefix(&path)?;
                            let rel_str = canonicalized_path_to_string(relative, true)?;
                            let name = format!("{dir_name}/{rel_str}");
                            files.push((name, entry_path, size));
                            dir_has_file = true;
                        }
                    }
                    Err(err) => {
                        warn!(
                            "[SEND] Walkdir error on entry in '{}': {}",
                            path.display(),
                            err
                        );
                        anyhow::bail!("Cannot read entire folder {}: {}", path.display(), err);
                    }
                }
            }
            anyhow::ensure!(
                dir_has_file,
                "Folder '{}' contains no files to share.",
                path.display()
            );
        } else {
            anyhow::bail!(
                "path '{}' is neither a regular file nor a directory",
                path.display()
            );
        }
    }

    anyhow::ensure!(
        !files.is_empty(),
        "Selected items contain no files to share."
    );
    Ok(files)
}

/// Allocates a unique top-level collection name, appending ` (2)`, ` (3)`, etc. on collision.
///
/// For files, the suffix is inserted before the final extension (dotfiles like `.gitignore`
/// keep their name intact before the suffix).
fn allocate_unique_name(used: &mut HashSet<String>, candidate: &str, is_dir: bool) -> String {
    if used.insert(candidate.to_string()) {
        return candidate.to_string();
    }
    let (stem, ext) = if is_dir {
        (candidate, "")
    } else if let Some(dot) = candidate.rfind('.') {
        if dot > 0 {
            (&candidate[..dot], &candidate[dot..])
        } else {
            (candidate, "")
        }
    } else {
        (candidate, "")
    };
    let mut index = 2u32;
    loop {
        let next = format!("{stem} ({index}){ext}");
        if used.insert(next.clone()) {
            return next;
        }
        index += 1;
    }
}

/// Adds all collected files to the local blob store and builds a collection root [`TempTag`].
async fn import_with_progress(
    files: Vec<(String, PathBuf, u64)>,
    db: &FsStore,
    reporter: &impl SendProgressReporter,
) -> anyhow::Result<(TempTag, u64)> {
    anyhow::ensure!(!files.is_empty(), "No files to import");

    let mut total_expected_bytes = sum_sizes(files.iter().map(|(_, _, sz)| *sz))?;
    let progress_step = (total_expected_bytes / 100).max(256 * 1024);
    let mut imported_so_far = 0u64;
    let mut last_reported = 0u64;
    let mut names_and_tags = Vec::with_capacity(files.len());

    for (name, file_path, expected_size) in files {
        let import = db.add_path_with_opts(AddPathOptions {
            path: file_path,
            mode: ImportMode::TryReference,
            format: BlobFormat::Raw,
        });

        let mut stream = import.stream().await;
        let mut item_size = expected_size;
        let mut file_done = 0u64;
        let temp_tag = loop {
            let item = stream
                .next()
                .await
                .ok_or_else(|| anyhow::anyhow!("import stream ended without a tag"))?;

            match item {
                AddProgressItem::Size(size) => {
                    if size != expected_size {
                        let without_expected = total_expected_bytes.saturating_sub(expected_size);
                        total_expected_bytes = sum_sizes([without_expected, size].into_iter())?;
                    }
                    item_size = size;
                    reporter.report(SendProgress::Importing {
                        file_name: name.clone(),
                        bytes_done: imported_so_far,
                        bytes_total: total_expected_bytes.max(imported_so_far),
                    });
                    last_reported = imported_so_far;
                }
                // TryReference hashes in-place via OutboardProgress without emitting CopyProgress.
                AddProgressItem::CopyProgress(offset)
                | AddProgressItem::OutboardProgress(offset) => {
                    file_done = file_done.max(offset.min(item_size));
                    let cumulative = sum_sizes([imported_so_far, file_done].into_iter())?;
                    if cumulative >= last_reported.saturating_add(progress_step)
                        || file_done == item_size
                    {
                        reporter.report(SendProgress::Importing {
                            file_name: name.clone(),
                            bytes_done: cumulative,
                            bytes_total: total_expected_bytes.max(cumulative),
                        });
                        last_reported = cumulative;
                    }
                }
                AddProgressItem::CopyDone => {}
                AddProgressItem::Error(cause) => {
                    anyhow::bail!("error importing {}: {}", name, cause);
                }
                AddProgressItem::Done(tt) => {
                    break tt;
                }
            }
        };
        imported_so_far = sum_sizes([imported_so_far, item_size].into_iter())?;
        if imported_so_far > last_reported {
            reporter.report(SendProgress::Importing {
                file_name: name.clone(),
                bytes_done: imported_so_far,
                bytes_total: total_expected_bytes.max(imported_so_far),
            });
            last_reported = imported_so_far;
        }
        names_and_tags.push((name, temp_tag, item_size));
    }

    names_and_tags.sort_by(|(a, _, _), (b, _, _)| a.cmp(b));
    let total_size = sum_sizes(names_and_tags.iter().map(|(_, _, size)| *size))?;

    // Build the collection from sorted (name, hash) pairs
    let (collection, tags) = names_and_tags
        .into_iter()
        .map(|(name, tag, _)| ((name, tag.hash()), tag))
        .unzip::<_, _, Collection, Vec<_>>();

    // Store collection in blob store; returns TempTag protecting the HashSeq
    let temp_tag = collection.store(db.as_ref()).await?;
    drop(tags);

    reporter.report(SendProgress::ImportDone { total_size });
    Ok((temp_tag, total_size))
}

// ─── Export Helpers ──────────────────────────────────────────────

/// Exports all blobs in the given collection into the target destination directory.
async fn export_with_progress(
    db: &FsStore,
    collection: Collection,
    destination_dir: &str,
    expected_total: u64,
    reporter: &impl ReceiveProgressReporter,
) -> anyhow::Result<(Vec<String>, u64)> {
    export_with_progress_interval(
        db,
        collection,
        destination_dir,
        expected_total,
        reporter,
        PROGRESS_REPORT_INTERVAL,
    )
    .await
}

async fn export_with_progress_interval(
    db: &FsStore,
    collection: Collection,
    destination_dir: &str,
    expected_total: u64,
    reporter: &impl ReceiveProgressReporter,
    report_interval: Duration,
) -> anyhow::Result<(Vec<String>, u64)> {
    tokio::fs::create_dir_all(destination_dir).await?;
    let root = tokio::fs::canonicalize(destination_dir).await?;
    let mut exported_paths = Vec::new();
    let mut total_bytes = 0u64;
    // Progress is reported against the whole collection, not per file: a
    // per-file fraction would hit 100% after the first file of a folder.
    let mut exported_so_far = 0u64;

    for (name, hash) in collection.iter() {
        let target = get_export_path(&root, name)?;
        // Validate filesystem components too: lexical checks alone do not stop
        // a pre-existing symlink from redirecting writes outside the destination.
        let relative_parent = target.parent().unwrap().strip_prefix(&root)?;
        let mut parent = root.clone();
        for component in relative_parent.components() {
            parent.push(component);
            match tokio::fs::create_dir(&parent).await {
                Ok(()) => {}
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {}
                Err(e) => return Err(e.into()),
            }
            let metadata = tokio::fs::symlink_metadata(&parent).await?;
            anyhow::ensure!(
                metadata.is_dir() && !metadata.is_symlink(),
                "Export parent is not a regular directory: {}",
                parent.display()
            );
        }

        // create_new atomically refuses existing files and dangling symlinks.
        let mut output = match tokio::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&target)
            .await
        {
            Ok(file) => file,
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {
                anyhow::bail!(
                    "Cannot save '{}': a file with that name already exists in '{}'. Choose another folder and try again.",
                    name,
                    destination_dir
                );
            }
            Err(e) => return Err(e.into()),
        };
        let mut pending = PendingExport(Some(target.clone()));
        reporter.report(ReceiveProgress::Exporting {
            file_name: name.clone(),
            bytes_exported: exported_so_far,
            bytes_total: expected_total,
        });
        let mut reader = db.reader(*hash);
        let mut buf = vec![0u8; EXPORT_BUFFER_SIZE];
        let mut copied = 0u64;
        let mut last_report = Instant::now();
        loop {
            let read = reader.read(&mut buf).await?;
            if read == 0 {
                break;
            }
            output.write_all(&buf[..read]).await?;
            let chunk = read as u64;
            copied = sum_sizes([copied, chunk].into_iter())?;
            exported_so_far = sum_sizes([exported_so_far, chunk].into_iter())?;
            if last_report.elapsed() >= report_interval {
                reporter.report(ReceiveProgress::Exporting {
                    file_name: name.clone(),
                    bytes_exported: exported_so_far,
                    bytes_total: expected_total.max(exported_so_far),
                });
                last_report = Instant::now();
            }
        }
        output.flush().await?;
        drop(output);
        pending.0 = None;
        total_bytes = sum_sizes([total_bytes, copied].into_iter())?;
        reporter.report(ReceiveProgress::Exporting {
            file_name: name.clone(),
            bytes_exported: exported_so_far,
            bytes_total: expected_total.max(exported_so_far),
        });
        exported_paths.push(target.to_string_lossy().to_string());
    }

    Ok((exported_paths, total_bytes))
}

/// Remove a partial output if copying fails or its future is cancelled.
struct PendingExport(Option<PathBuf>);

impl Drop for PendingExport {
    fn drop(&mut self) {
        if let Some(path) = &self.0 {
            let _ = std::fs::remove_file(path);
        }
    }
}

fn download_progress_values(offset: u64, total_size: u64) -> (u64, f64) {
    if total_size == 0 {
        return (0, 0.0);
    }
    // `GetProgressItem::Progress` can slightly exceed the sum of child sizes
    // due to framing/verification bytes; clamp both values for display.
    let bytes_downloaded = offset.min(total_size);
    let pct = ((bytes_downloaded as f64 / total_size as f64) * 100.0).min(100.0);
    (bytes_downloaded, pct)
}

fn sum_sizes(mut sizes: impl Iterator<Item = u64>) -> anyhow::Result<u64> {
    sizes.try_fold(0u64, |total, size| {
        total
            .checked_add(size)
            .ok_or_else(|| anyhow::anyhow!("Transfer size exceeds supported range"))
    })
}

// ─── Path Utilities ──────────────────────────────────────────────

/// Validates an individual path component of an exported file.
///
/// Disallows directory traversal sequences (`..`, `.`), empty components,
/// path separators, and null bytes.
fn validate_path_component(component: &str) -> anyhow::Result<()> {
    anyhow::ensure!(!component.is_empty(), "Path component cannot be empty");
    anyhow::ensure!(
        component != "." && component != "..",
        "Path components cannot contain relative traversal segments ('.' or '..')"
    );
    anyhow::ensure!(
        !component.contains('/')
            && !component.contains('\\')
            && !component.contains('\0')
            && !component.contains(':'),
        "Path component cannot contain path separators or null bytes"
    );
    Ok(())
}

/// Constructs a safe export destination path under the given root directory.
///
/// Prevents path traversal vulnerabilities by validating every component
/// and verifying that the final path resides strictly within the root destination directory.
fn get_export_path(root: &Path, name: &str) -> anyhow::Result<PathBuf> {
    anyhow::ensure!(!name.is_empty(), "Export file name cannot be empty");
    let parts = name.split('/');
    let mut path = root.to_path_buf();
    for part in parts {
        validate_path_component(part)?;
        path.push(part);
    }

    // Guard against directory traversal
    if !path.starts_with(root) {
        anyhow::bail!("Path traversal security violation detected: '{}'", name);
    }

    Ok(path)
}

/// Converts a `Path` into a standardized, forward-slash separated relative path string.
fn canonicalized_path_to_string(
    path: impl AsRef<Path>,
    must_be_relative: bool,
) -> anyhow::Result<String> {
    let mut path_str = String::new();
    let parts = path
        .as_ref()
        .components()
        .filter_map(|c| match c {
            Component::Normal(x) => {
                let c = match x.to_str() {
                    Some(c) => c,
                    None => return Some(Err(anyhow::anyhow!("Invalid unicode character in path"))),
                };

                if validate_path_component(c).is_ok() {
                    Some(Ok(c))
                } else {
                    Some(Err(anyhow::anyhow!(
                        "Invalid character in path component {:?}",
                        c
                    )))
                }
            }
            Component::RootDir => {
                if must_be_relative {
                    Some(Err(anyhow::anyhow!("Invalid path component {:?}", c)))
                } else {
                    path_str.push('/');
                    None
                }
            }
            _ => Some(Err(anyhow::anyhow!(
                "Invalid relative path component {:?}",
                c
            ))),
        })
        .collect::<anyhow::Result<Vec<_>>>()?;
    let parts = parts.join("/");
    path_str.push_str(&parts);
    Ok(path_str)
}

// ─── Unit / Integration Tests ────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    static TEST_LOCK: LazyLock<tokio::sync::Mutex<()>> =
        LazyLock::new(|| tokio::sync::Mutex::new(()));

    #[test]
    fn test_peer_state_covers_waiting_connected_and_finished() {
        assert_eq!(peer_state_from(0, false), SendPeerState::Waiting);
        assert_eq!(peer_state_from(1, true), SendPeerState::Connected);
        assert_eq!(peer_state_from(2, true), SendPeerState::Connected);
        assert_eq!(peer_state_from(0, true), SendPeerState::Finished);
    }

    struct TestSendReporter {
        events: Arc<Mutex<Vec<SendProgress>>>,
    }

    impl SendProgressReporter for TestSendReporter {
        fn report(&self, progress: SendProgress) {
            self.events.lock().push(progress);
        }
    }

    struct TestReceiveReporter {
        events: Arc<Mutex<Vec<ReceiveProgress>>>,
    }

    impl ReceiveProgressReporter for TestReceiveReporter {
        fn report(&self, progress: ReceiveProgress) {
            self.events.lock().push(progress);
        }
    }

    #[tokio::test]
    async fn test_send_receive_local() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let temp_base = std::env::temp_dir().join(format!("sendme-test-{}", rand::random::<u32>()));
        tokio::fs::create_dir_all(&temp_base).await?;

        let source_dir = temp_base.join("source");
        let temp_dir = temp_base.join("temp");
        let dest_dir = temp_base.join("dest");

        tokio::fs::create_dir_all(&source_dir).await?;
        tokio::fs::create_dir_all(&temp_dir).await?;
        tokio::fs::create_dir_all(&dest_dir).await?;

        // Create a test file
        let file_path = source_dir.join("hello.txt");
        let file_content = b"Hello from Sendme P2P File Sharing Bridge!";
        tokio::fs::write(&file_path, file_content).await?;

        // Start send
        let send_events = Arc::new(Mutex::new(Vec::new()));
        let send_reporter = TestSendReporter {
            events: send_events.clone(),
        };

        start_send_inner(
            vec![file_path.to_string_lossy().to_string()],
            temp_dir.to_string_lossy().to_string(),
            &send_reporter,
        )
        .await?;

        // Extract ticket
        let mut ticket_str = String::new();
        {
            let events = send_events.lock();
            for event in events.iter() {
                if let SendProgress::Sharing { ticket } = event {
                    ticket_str = ticket.clone();
                }
            }
        }
        assert!(!ticket_str.is_empty(), "Ticket should not be empty");

        // Start receive
        let receive_events = Arc::new(Mutex::new(Vec::new()));
        let receive_reporter = TestReceiveReporter {
            events: receive_events.clone(),
        };

        start_receive_inner(
            ticket_str,
            temp_dir.to_string_lossy().to_string(),
            dest_dir.to_string_lossy().to_string(),
            &receive_reporter,
        )
        .await?;

        // Verify the received file content
        let received_file_path = dest_dir.join("hello.txt");
        assert!(
            received_file_path.exists(),
            "Received file should exist at path"
        );

        let received_content = tokio::fs::read(&received_file_path).await?;
        assert_eq!(received_content, file_content, "Content should match");

        // Ensure transfer events show finished status
        let mut finished = false;
        {
            let events = receive_events.lock();
            for event in events.iter() {
                if let ReceiveProgress::Finished {
                    total_files,
                    total_bytes,
                    ..
                } = event
                {
                    assert_eq!(*total_files, 1);
                    assert_eq!(*total_bytes, file_content.len() as u64);
                    finished = true;
                }
            }
        }
        assert!(finished, "Receive should finish successfully");

        // Stop active send session and verify cleanup
        stop_send()?;
        tokio::fs::remove_dir_all(&temp_base).await?;

        Ok(())
    }

    #[tokio::test]
    async fn test_send_receive_folder_local() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let temp_base =
            std::env::temp_dir().join(format!("sendme-folder-test-{}", rand::random::<u32>()));
        tokio::fs::create_dir_all(&temp_base).await?;

        let source_root = temp_base.join("source");
        let shared_folder = source_root.join("my_shared_project");
        let sub_folder = shared_folder.join("nested").join("docs");
        let temp_dir = temp_base.join("temp");
        let dest_dir = temp_base.join("dest");

        tokio::fs::create_dir_all(&sub_folder).await?;
        tokio::fs::create_dir_all(&temp_dir).await?;
        tokio::fs::create_dir_all(&dest_dir).await?;

        // Create multiple nested test files
        let file1_path = shared_folder.join("readme.md");
        let file1_content = b"# Shared Project\nThis is a root folder file.";
        tokio::fs::write(&file1_path, file1_content).await?;

        let file2_path = sub_folder.join("config.json");
        let file2_content = br#"{"status": "ok", "nested": true}"#;
        tokio::fs::write(&file2_path, file2_content).await?;

        let send_events = Arc::new(Mutex::new(Vec::new()));
        let send_reporter = TestSendReporter {
            events: send_events.clone(),
        };

        // Test sending with trailing slash to test path normalization
        let send_path_str = format!("{}/", shared_folder.to_string_lossy());
        start_send_inner(
            vec![send_path_str],
            temp_dir.to_string_lossy().to_string(),
            &send_reporter,
        )
        .await?;

        let mut ticket_str = String::new();
        {
            let events = send_events.lock();
            for event in events.iter() {
                if let SendProgress::Sharing { ticket } = event {
                    ticket_str = ticket.clone();
                }
            }
        }
        assert!(!ticket_str.is_empty(), "Ticket should not be empty");

        let receive_events = Arc::new(Mutex::new(Vec::new()));
        let receive_reporter = TestReceiveReporter {
            events: receive_events.clone(),
        };

        start_receive_inner(
            ticket_str,
            temp_dir.to_string_lossy().to_string(),
            dest_dir.to_string_lossy().to_string(),
            &receive_reporter,
        )
        .await?;

        // Verify folder hierarchy in dest_dir
        let received_file1 = dest_dir.join("my_shared_project").join("readme.md");
        let received_file2 = dest_dir
            .join("my_shared_project")
            .join("nested")
            .join("docs")
            .join("config.json");

        assert!(
            received_file1.exists(),
            "Received file1 should exist at {}",
            received_file1.display()
        );
        assert!(
            received_file2.exists(),
            "Received file2 should exist at {}",
            received_file2.display()
        );

        let read_content1 = tokio::fs::read(&received_file1).await?;
        let read_content2 = tokio::fs::read(&received_file2).await?;

        assert_eq!(read_content1, file1_content);
        assert_eq!(read_content2, file2_content);

        assert!(receive_events.lock().iter().any(|event| matches!(event,
            ReceiveProgress::Finished { total_files: 2, total_bytes, .. }
            if *total_bytes == (file1_content.len() + file2_content.len()) as u64)));

        stop_send()?;
        tokio::fs::remove_dir_all(&temp_base).await?;

        Ok(())
    }

    #[test]
    fn test_path_validation_and_security() {
        // Valid component
        assert!(validate_path_component("hello.txt").is_ok());
        assert!(validate_path_component("my_folder").is_ok());

        // Invalid components
        assert!(validate_path_component("..").is_err());
        assert!(validate_path_component(".").is_err());
        assert!(validate_path_component("").is_err());
        assert!(validate_path_component("sub/dir").is_err());
        assert!(validate_path_component("sub\\dir").is_err());
        assert!(validate_path_component("null\0byte").is_err());

        // Path export tests
        let root = Path::new("/downloads");
        let safe_path = get_export_path(root, "docs/report.pdf").unwrap();
        assert_eq!(safe_path, PathBuf::from("/downloads/docs/report.pdf"));

        // Path traversal attempts must fail
        assert!(get_export_path(root, "../secret.txt").is_err());
        assert!(get_export_path(root, "docs/../../secret.txt").is_err());
        assert!(get_export_path(root, "").is_err());
    }

    #[tokio::test]
    async fn test_stop_send_cleanup() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let temp_base =
            std::env::temp_dir().join(format!("sendme-cleanup-test-{}", rand::random::<u32>()));
        let temp_dir = temp_base.join("temp");
        let source_dir = temp_base.join("source");

        tokio::fs::create_dir_all(&temp_dir).await?;
        tokio::fs::create_dir_all(&source_dir).await?;

        let test_file = source_dir.join("sample.txt");
        tokio::fs::write(&test_file, b"sample content for cleanup test").await?;

        let send_events = Arc::new(Mutex::new(Vec::new()));
        let send_reporter = TestSendReporter {
            events: send_events.clone(),
        };

        start_send_inner(
            vec![test_file.to_string_lossy().to_string()],
            temp_dir.to_string_lossy().to_string(),
            &send_reporter,
        )
        .await?;

        // Verify active send session is registered
        {
            let guard = ACTIVE_SEND.lock();
            assert!(
                guard.is_some(),
                "ACTIVE_SEND should contain an active session"
            );
        }

        // Call stop_send
        stop_send()?;

        // Wait briefly for async cleanup task to complete
        tokio::time::sleep(Duration::from_millis(200)).await;

        // Verify ACTIVE_SEND is now None
        {
            let guard = ACTIVE_SEND.lock();
            assert!(
                guard.is_none(),
                "ACTIVE_SEND should be None after stop_send"
            );
        }

        tokio::fs::remove_dir_all(&temp_base).await?;
        Ok(())
    }

    #[tokio::test]
    async fn test_send_nonexistent_path() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let send_events = Arc::new(Mutex::new(Vec::new()));
        let send_reporter = TestSendReporter {
            events: send_events.clone(),
        };

        let res = start_send_inner(
            vec!["/nonexistent/path/that/does/not/exist.xyz".to_string()],
            std::env::temp_dir().to_string_lossy().to_string(),
            &send_reporter,
        )
        .await;

        assert!(res.is_err(), "Should return error for non-existent path");
        Ok(())
    }

    #[tokio::test]
    async fn test_send_empty_paths_fails() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let send_events = Arc::new(Mutex::new(Vec::new()));
        let send_reporter = TestSendReporter {
            events: send_events.clone(),
        };

        let res = start_send_inner(
            vec![],
            std::env::temp_dir().to_string_lossy().to_string(),
            &send_reporter,
        )
        .await;

        assert!(res.is_err(), "Should return error for empty path list");
        Ok(())
    }

    #[tokio::test]
    async fn test_receive_invalid_ticket() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let receive_events = Arc::new(Mutex::new(Vec::new()));
        let receive_reporter = TestReceiveReporter {
            events: receive_events.clone(),
        };

        let res = start_receive_inner(
            "not-a-valid-iroh-ticket".to_string(),
            std::env::temp_dir().to_string_lossy().to_string(),
            std::env::temp_dir().to_string_lossy().to_string(),
            &receive_reporter,
        )
        .await;

        assert!(res.is_err(), "Should return error for invalid ticket");
        // Verify active receive session was cleaned up
        let guard = ACTIVE_RECEIVE.lock();
        assert!(guard.is_none(), "ACTIVE_RECEIVE should be None");
        Ok(())
    }

    #[test]
    fn test_root_path_parent_resolution() {
        let root_path = Path::new("/");
        let root = root_path.parent().unwrap_or_else(|| Path::new("/"));
        assert_eq!(root, Path::new("/"));
    }
    #[test]
    fn test_size_overflow() {
        assert_eq!(sum_sizes([10, 20].into_iter()).unwrap(), 30);
        assert!(sum_sizes([u64::MAX, 1].into_iter()).is_err());
    }

    #[test]
    fn test_download_progress_values_clamps_overhead_and_zero_total() {
        assert_eq!(download_progress_values(500, 0), (0, 0.0));
        assert_eq!(download_progress_values(250, 1000), (250, 25.0));
        assert_eq!(download_progress_values(507_917, 507_405), (507_405, 100.0));
    }

    #[tokio::test]
    async fn test_cancel_receive_reclaims_store() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        struct CancelOnConnect;
        impl ReceiveProgressReporter for CancelOnConnect {
            fn report(&self, progress: ReceiveProgress) {
                if matches!(progress, ReceiveProgress::Connecting) {
                    cancel_receive().unwrap();
                }
            }
        }
        let base = std::env::temp_dir().join(format!("sendme-cancel-{}", rand::random::<u64>()));
        tokio::fs::create_dir_all(&base).await?;
        let ticket = BlobTicket::new(
            iroh::SecretKey::generate().public().into(),
            iroh_blobs::Hash::new(b"test"),
            BlobFormat::HashSeq,
        );
        tokio::time::timeout(
            Duration::from_secs(10),
            start_receive_inner(
                ticket.to_string(),
                base.to_string_lossy().into_owned(),
                base.join("dest").to_string_lossy().into_owned(),
                &CancelOnConnect,
            ),
        )
        .await??;
        assert!(ACTIVE_RECEIVE.lock().is_none());
        assert!(tokio::fs::read_dir(&base)
            .await?
            .next_entry()
            .await?
            .is_none());
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[tokio::test]
    async fn test_stop_send_during_preparation() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        struct StopOnStart;
        impl SendProgressReporter for StopOnStart {
            fn report(&self, progress: SendProgress) {
                if matches!(progress, SendProgress::StartingEndpoint) {
                    stop_send().unwrap();
                }
                assert!(!matches!(progress, SendProgress::Sharing { .. }));
            }
        }
        let base = std::env::temp_dir().join(format!("sendme-stop-{}", rand::random::<u64>()));
        tokio::fs::create_dir_all(&base).await?;
        let source = base.join("source.txt");
        tokio::fs::write(&source, b"test").await?;
        let result = start_send_inner(
            vec![source.to_string_lossy().into_owned()],
            base.to_string_lossy().into_owned(),
            &StopOnStart,
        )
        .await;
        assert!(result.is_err());
        assert!(ACTIVE_SEND.lock().is_none());
        assert_eq!(std::fs::read_dir(&base)?.count(), 1);
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[tokio::test]
    async fn test_export_refuses_overwrite_and_removes_failed_output() -> anyhow::Result<()> {
        let base = std::env::temp_dir().join(format!("sendme-export-{}", rand::random::<u64>()));
        let db = FsStore::load(base.join("store")).await?;
        let dest = base.join("dest");
        tokio::fs::create_dir_all(&dest).await?;
        let tag = db.add_slice(b"new content").await?;
        let reporter = TestReceiveReporter {
            events: Arc::new(Mutex::new(Vec::new())),
        };
        let collection: Collection = [("file.txt".to_string(), tag.hash)].into_iter().collect();
        tokio::fs::write(dest.join("file.txt"), b"existing").await?;
        assert!(
            export_with_progress(&db, collection, dest.to_str().unwrap(), 0, &reporter)
                .await
                .is_err()
        );
        assert_eq!(tokio::fs::read(dest.join("file.txt")).await?, b"existing");
        let missing: Collection = [("missing.txt".to_string(), iroh_blobs::Hash::new(b"missing"))]
            .into_iter()
            .collect();
        assert!(
            export_with_progress(&db, missing, dest.to_str().unwrap(), 0, &reporter)
                .await
                .is_err()
        );
        assert!(!dest.join("missing.txt").exists());
        db.shutdown().await?;
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn test_export_rejects_symlinks() -> anyhow::Result<()> {
        use std::os::unix::fs::symlink;
        let base = std::env::temp_dir().join(format!("sendme-symlink-{}", rand::random::<u64>()));
        let db = FsStore::load(base.join("store")).await?;
        let dest = base.join("dest");
        let outside = base.join("outside");
        tokio::fs::create_dir_all(&dest).await?;
        tokio::fs::create_dir_all(&outside).await?;
        symlink(&outside, dest.join("escape"))?;
        symlink(outside.join("missing.txt"), dest.join("dangling.txt"))?;
        let tag = db.add_slice(b"content").await?;
        let reporter = TestReceiveReporter {
            events: Arc::new(Mutex::new(Vec::new())),
        };
        for name in [
            "escape/file.txt",
            "dangling.txt",
            "../outside/file.txt",
            "C:escape",
        ] {
            let collection = [(name.to_string(), tag.hash)].into_iter().collect();
            assert!(
                export_with_progress(&db, collection, dest.to_str().unwrap(), 0, &reporter)
                    .await
                    .is_err(),
                "{name}"
            );
        }
        assert_eq!(std::fs::read_dir(&outside)?.count(), 0);
        db.shutdown().await?;
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[test]
    fn test_peer_count_stays_at_zero_and_reaches_finished() {
        // Regression: two connections ending together both wrote `count - 1`,
        // leaving the count at 1 so the UI never left "Connected".
        ACTIVE_PEERS.store(2, Ordering::SeqCst);
        assert_eq!(
            peer_state_from(ACTIVE_PEERS.load(Ordering::SeqCst), true),
            SendPeerState::Connected
        );
        std::thread::scope(|scope| {
            for _ in 0..2 {
                scope.spawn(record_peer_left);
            }
        });
        assert_eq!(ACTIVE_PEERS.load(Ordering::SeqCst), 0);
        assert_eq!(peer_state_from(0, true), SendPeerState::Finished);

        // Further departures cannot push the count below zero.
        assert_eq!(record_peer_left(), 0);
        ACTIVE_PEERS.store(0, Ordering::SeqCst);
        PEER_EVER_CONNECTED.store(false, Ordering::SeqCst);
    }

    #[tokio::test]
    async fn test_export_reports_cumulative_progress() -> anyhow::Result<()> {
        // Regression: each file reported its own 0..n range, so a folder hit
        // 100% after the first file and fell back to 0 for the next one.
        let base = std::env::temp_dir().join(format!("sendme-progress-{}", rand::random::<u64>()));
        let db = FsStore::load(base.join("store")).await?;
        let dest = base.join("dest");
        tokio::fs::create_dir_all(&dest).await?;
        let first = b"first file";
        let second = b"second file body";
        let total = (first.len() + second.len()) as u64;
        let a = db.add_slice(first).await?;
        let b = db.add_slice(second).await?;
        let reporter = TestReceiveReporter {
            events: Arc::new(Mutex::new(Vec::new())),
        };
        let collection: Collection = [("a.txt".to_string(), a.hash), ("b.txt".to_string(), b.hash)]
            .into_iter()
            .collect();

        let (paths, copied) =
            export_with_progress(&db, collection, dest.to_str().unwrap(), total, &reporter).await?;

        assert_eq!(paths.len(), 2);
        assert_eq!(copied, total);
        let reported: Vec<u64> = reporter
            .events
            .lock()
            .iter()
            .filter_map(|event| match event {
                ReceiveProgress::Exporting { bytes_exported, .. } => Some(*bytes_exported),
                _ => None,
            })
            .collect();
        assert!(!reported.is_empty());
        assert!(
            reported.windows(2).all(|pair| pair[0] <= pair[1]),
            "export progress went backwards: {reported:?}"
        );
        assert_eq!(reported.last().copied(), Some(total));
        db.shutdown().await?;
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[tokio::test]
    async fn test_export_reports_mid_file_progress() -> anyhow::Result<()> {
        let base =
            std::env::temp_dir().join(format!("sendme-mid-export-{}", rand::random::<u64>()));
        let db = FsStore::load(base.join("store")).await?;
        let dest = base.join("dest");
        tokio::fs::create_dir_all(&dest).await?;
        let payload = vec![0x5Au8; EXPORT_BUFFER_SIZE * 2 + 1024];
        let total = payload.len() as u64;
        let tag = db.add_slice(&payload).await?;
        let reporter = TestReceiveReporter {
            events: Arc::new(Mutex::new(Vec::new())),
        };
        let collection: Collection = [("large.bin".to_string(), tag.hash)].into_iter().collect();

        let (paths, copied) = export_with_progress_interval(
            &db,
            collection,
            dest.to_str().unwrap(),
            total,
            &reporter,
            Duration::ZERO,
        )
        .await?;

        assert_eq!(paths.len(), 1);
        assert_eq!(copied, total);
        let reported: Vec<u64> = reporter
            .events
            .lock()
            .iter()
            .filter_map(|event| match event {
                ReceiveProgress::Exporting { bytes_exported, .. } => Some(*bytes_exported),
                _ => None,
            })
            .collect();
        assert!(
            reported.iter().any(|&b| b > 0 && b < total),
            "expected intermediate export progress for single large file, got {reported:?}"
        );
        assert!(
            reported.windows(2).all(|pair| pair[0] <= pair[1]),
            "export progress went backwards: {reported:?}"
        );
        assert_eq!(reported.last().copied(), Some(total));
        assert_eq!(tokio::fs::read(dest.join("large.bin")).await?, payload);
        db.shutdown().await?;
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[tokio::test]
    async fn test_import_reports_cumulative_progress() -> anyhow::Result<()> {
        let base =
            std::env::temp_dir().join(format!("sendme-import-prog-{}", rand::random::<u64>()));
        let folder = base.join("bundle");
        tokio::fs::create_dir_all(&folder).await?;
        let first = vec![b'a'; 64 * 1024];
        let second = vec![b'b'; 96 * 1024];
        let total = (first.len() + second.len()) as u64;
        tokio::fs::write(folder.join("first.bin"), &first).await?;
        tokio::fs::write(folder.join("second.bin"), &second).await?;

        let db = FsStore::load(base.join("store")).await?;
        let reporter = TestSendReporter {
            events: Arc::new(Mutex::new(Vec::new())),
        };
        let cancel_rx = SEND_CANCEL.subscribe();
        let files = collect_files_for_import(
            vec![folder.to_string_lossy().into_owned()],
            &cancel_rx,
            u64::MAX,
        )?;
        let (_tag, imported_size) = import_with_progress(files, &db, &reporter).await?;
        assert_eq!(imported_size, total);

        let reported: Vec<(u64, u64)> = reporter
            .events
            .lock()
            .iter()
            .filter_map(|event| match event {
                SendProgress::Importing {
                    bytes_done,
                    bytes_total,
                    ..
                } => Some((*bytes_done, *bytes_total)),
                _ => None,
            })
            .collect();
        assert!(!reported.is_empty());
        assert!(
            reported.iter().all(|&(_, b_total)| b_total == total),
            "expected cumulative total {total}, got {reported:?}"
        );
        assert!(
            reported.windows(2).all(|w| w[0].0 <= w[1].0),
            "import progress went backwards: {reported:?}"
        );
        assert_eq!(reported.last().copied(), Some((total, total)));

        db.shutdown().await?;
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[test]
    fn test_allocate_unique_name() {
        let mut used = HashSet::new();
        assert_eq!(
            allocate_unique_name(&mut used, "report.pdf", false),
            "report.pdf"
        );
        assert_eq!(
            allocate_unique_name(&mut used, "report.pdf", false),
            "report (2).pdf"
        );
        assert_eq!(
            allocate_unique_name(&mut used, "report (2).pdf", false),
            "report (2) (2).pdf"
        );
        assert_eq!(
            allocate_unique_name(&mut used, "report.pdf", false),
            "report (3).pdf"
        );
        assert_eq!(
            allocate_unique_name(&mut used, ".gitignore", false),
            ".gitignore"
        );
        assert_eq!(
            allocate_unique_name(&mut used, ".gitignore", false),
            ".gitignore (2)"
        );
        assert_eq!(allocate_unique_name(&mut used, "Photos", true), "Photos");
        assert_eq!(
            allocate_unique_name(&mut used, "Photos", true),
            "Photos (2)"
        );
    }

    #[tokio::test]
    async fn test_send_deduplicates_duplicate_paths_and_disambiguates_basenames(
    ) -> anyhow::Result<()> {
        let base = std::env::temp_dir().join(format!("sendme-dedupe-{}", rand::random::<u64>()));
        let dir_a = base.join("a");
        let dir_b = base.join("b");
        tokio::fs::create_dir_all(&dir_a).await?;
        tokio::fs::create_dir_all(&dir_b).await?;
        let file_a = dir_a.join("note.txt");
        let file_b = dir_b.join("note.txt");
        let extra = dir_a.join("extra.txt");
        tokio::fs::write(&file_a, b"from A").await?;
        tokio::fs::write(&file_b, b"from B").await?;
        tokio::fs::write(&extra, b"extra").await?;

        let cancel_rx = SEND_CANCEL.subscribe();
        let files = collect_files_for_import(
            vec![
                file_a.to_string_lossy().into_owned(),
                file_b.to_string_lossy().into_owned(),
                // Duplicate canonical file should be ignored
                file_a.to_string_lossy().into_owned(),
                // Folder containing already-selected file_a skips duplicate file_a
                dir_a.to_string_lossy().into_owned(),
            ],
            &cancel_rx,
            u64::MAX,
        )?;
        let names: Vec<&str> = files.iter().map(|(n, _, _)| n.as_str()).collect();
        assert_eq!(names, vec!["note.txt", "note (2).txt", "a/extra.txt"]);
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[tokio::test]
    async fn test_send_receive_multiple_files_and_folders() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let base = std::env::temp_dir().join(format!("sendme-multi-{}", rand::random::<u64>()));
        let dir_a = base.join("a");
        let dir_b = base.join("b");
        let folder = base.join("bundle");
        let temp = base.join("temp");
        let dest = base.join("dest");
        tokio::fs::create_dir_all(&dir_a).await?;
        tokio::fs::create_dir_all(&dir_b).await?;
        tokio::fs::create_dir_all(folder.join("sub")).await?;
        tokio::fs::create_dir_all(&temp).await?;
        tokio::fs::create_dir_all(&dest).await?;

        let file_a = dir_a.join("note.txt");
        let file_b = dir_b.join("note.txt");
        let nested = folder.join("sub").join("data.bin");
        tokio::fs::write(&file_a, b"first note").await?;
        tokio::fs::write(&file_b, b"second note").await?;
        tokio::fs::write(&nested, b"nested bytes").await?;

        let send_events = Arc::new(Mutex::new(Vec::new()));
        let send_reporter = TestSendReporter {
            events: send_events.clone(),
        };
        start_send_inner(
            vec![
                file_a.to_string_lossy().into_owned(),
                file_b.to_string_lossy().into_owned(),
                folder.to_string_lossy().into_owned(),
            ],
            temp.to_string_lossy().into_owned(),
            &send_reporter,
        )
        .await?;

        let ticket = send_events
            .lock()
            .iter()
            .find_map(|e| match e {
                SendProgress::Sharing { ticket } => Some(ticket.clone()),
                _ => None,
            })
            .expect("ticket should be emitted");

        let recv_events = Arc::new(Mutex::new(Vec::new()));
        let recv_reporter = TestReceiveReporter {
            events: recv_events.clone(),
        };
        start_receive_inner(
            ticket,
            temp.to_string_lossy().into_owned(),
            dest.to_string_lossy().into_owned(),
            &recv_reporter,
        )
        .await?;

        assert_eq!(tokio::fs::read(dest.join("note.txt")).await?, b"first note");
        assert_eq!(
            tokio::fs::read(dest.join("note (2).txt")).await?,
            b"second note"
        );
        assert_eq!(
            tokio::fs::read(dest.join("bundle/sub/data.bin")).await?,
            b"nested bytes"
        );
        assert!(recv_events
            .lock()
            .iter()
            .any(|e| matches!(e, ReceiveProgress::Finished { total_files: 3, .. })));

        stop_send()?;
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[tokio::test]
    async fn test_receive_accepts_whitespace_wrapped_ticket_and_clear_overwrite_error(
    ) -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let base = std::env::temp_dir().join(format!("sendme-wrap-{}", rand::random::<u64>()));
        let src = base.join("src");
        let temp = base.join("temp");
        let dest = base.join("dest");
        tokio::fs::create_dir_all(&src).await?;
        tokio::fs::create_dir_all(&temp).await?;
        tokio::fs::create_dir_all(&dest).await?;

        let file_path = src.join("note.txt");
        tokio::fs::write(&file_path, b"hello wrapped ticket").await?;

        let send_events = Arc::new(Mutex::new(Vec::new()));
        let send_reporter = TestSendReporter {
            events: send_events.clone(),
        };
        start_send_inner(
            vec![file_path.to_string_lossy().into_owned()],
            temp.to_string_lossy().into_owned(),
            &send_reporter,
        )
        .await?;

        let ticket = send_events
            .lock()
            .iter()
            .find_map(|e| match e {
                SendProgress::Sharing { ticket } => Some(ticket.clone()),
                _ => None,
            })
            .expect("ticket should be emitted");

        // Pre-create destination file to verify clear overwrite error, then remove it
        // and verify wrapped ticket succeeds.
        tokio::fs::write(dest.join("note.txt"), b"keep").await?;
        let wrapped = ticket
            .as_bytes()
            .chunks(32)
            .map(|c| std::str::from_utf8(c).unwrap())
            .collect::<Vec<_>>()
            .join("\n  ");

        let recv_events = Arc::new(Mutex::new(Vec::new()));
        let recv_reporter = TestReceiveReporter {
            events: recv_events.clone(),
        };
        start_receive_inner(
            wrapped.clone(),
            temp.to_string_lossy().into_owned(),
            dest.to_string_lossy().into_owned(),
            &recv_reporter,
        )
        .await?;

        let err = recv_events
            .lock()
            .iter()
            .find_map(|e| match e {
                ReceiveProgress::Failed { error } => Some(error.clone()),
                _ => None,
            })
            .expect("overwrite must fail");
        assert!(err.contains("already exists"), "unexpected error: {err}");
        assert_eq!(tokio::fs::read(dest.join("note.txt")).await?, b"keep");

        tokio::fs::remove_file(dest.join("note.txt")).await?;
        recv_events.lock().clear();
        start_receive_inner(
            wrapped,
            temp.to_string_lossy().into_owned(),
            dest.to_string_lossy().into_owned(),
            &recv_reporter,
        )
        .await?;
        assert_eq!(
            tokio::fs::read(dest.join("note.txt")).await?,
            b"hello wrapped ticket"
        );

        stop_send()?;
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[tokio::test]
    async fn test_stop_send_cancels_queued_start() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let base = std::env::temp_dir().join(format!("sendme-qstop-{}", rand::random::<u64>()));
        tokio::fs::create_dir_all(&base).await?;
        let file = base.join("item.txt");
        tokio::fs::write(&file, b"queued").await?;

        let lock_holder = SEND_START_LOCK.lock().await;
        let reporter = TestSendReporter {
            events: Arc::new(Mutex::new(Vec::new())),
        };
        let events = reporter.events.clone();
        let path_str = file.to_string_lossy().into_owned();
        let temp_str = base.to_string_lossy().into_owned();

        let task =
            tokio::spawn(
                async move { start_send_inner(vec![path_str], temp_str, &reporter).await },
            );
        tokio::task::yield_now().await;
        stop_send()?;
        drop(lock_holder);

        let result = task.await?;
        assert!(result.is_err());
        assert!(events.lock().is_empty());
        assert!(ACTIVE_SEND.lock().is_none());
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[tokio::test]
    async fn test_stale_stop_send_does_not_tear_down_newer_session() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let base = std::env::temp_dir().join(format!("sendme-stalesend-{}", rand::random::<u64>()));
        tokio::fs::create_dir_all(&base).await?;
        let file = base.join("sample.txt");
        tokio::fs::write(&file, b"session two").await?;

        let reporter = TestSendReporter {
            events: Arc::new(Mutex::new(Vec::new())),
        };
        let older_seq = SEND_SEQ.load(Ordering::SeqCst);
        start_send_inner(
            vec![file.to_string_lossy().into_owned()],
            base.to_string_lossy().into_owned(),
            &reporter,
        )
        .await?;
        let (active_seq, blobs_dir) = {
            let guard = ACTIVE_SEND.lock();
            let active = guard.as_ref().expect("active send");
            (active.seq, active.blobs_data_dir.clone())
        };
        assert!(active_seq > older_seq);

        ACTIVE_PEERS.store(1, Ordering::SeqCst);
        PEER_EVER_CONNECTED.store(true, Ordering::SeqCst);

        // A delayed cancellation captured before the newer session started must
        // neither tear down the newer active session nor reset its peer state.
        stop_send_up_to(older_seq);
        assert_eq!(ACTIVE_SEND.lock().as_ref().map(|s| s.seq), Some(active_seq));
        assert_eq!(ACTIVE_PEERS.load(Ordering::SeqCst), 1);
        assert!(PEER_EVER_CONNECTED.load(Ordering::SeqCst));

        stop_send()?;
        assert!(ACTIVE_SEND.lock().is_none());
        assert_eq!(ACTIVE_PEERS.load(Ordering::SeqCst), 0);
        assert!(!PEER_EVER_CONNECTED.load(Ordering::SeqCst));
        for _ in 0..40 {
            if !blobs_dir.exists() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        assert!(!blobs_dir.exists());
        tokio::fs::remove_dir_all(base).await?;
        Ok(())
    }

    #[tokio::test]
    async fn test_stale_cancel_receive_does_not_abort_newer_session() -> anyhow::Result<()> {
        let _guard = TEST_LOCK.lock().await;
        let older_seq = RECV_SEQ.fetch_add(1, Ordering::SeqCst) + 1;
        let newer_seq = RECV_SEQ.fetch_add(1, Ordering::SeqCst) + 1;
        let (tx, mut rx) = oneshot::channel::<()>();
        *ACTIVE_RECEIVE.lock() = Some(ReceiveSession {
            seq: newer_seq,
            cancel_tx: tx,
        });

        // A delayed cancellation from the older generation must not abort the
        // newer active receive session.
        cancel_receive_up_to(older_seq);
        clear_active_receive(older_seq);
        assert_eq!(
            ACTIVE_RECEIVE.lock().as_ref().map(|s| s.seq),
            Some(newer_seq)
        );
        assert!(matches!(
            rx.try_recv(),
            Err(tokio::sync::oneshot::error::TryRecvError::Empty)
        ));

        cancel_receive()?;
        assert!(ACTIVE_RECEIVE.lock().is_none());
        assert!(rx.try_recv().is_ok());
        Ok(())
    }
}
