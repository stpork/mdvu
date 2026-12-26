//! Watch the parent so atomic renames keep working. A delayed change belongs to
//! the document that was open at observation time, including on an A → B → A trip.
use super::{AppState, UserEvent};
use notify::{RecommendedWatcher, RecursiveMode, Watcher};
use std::{
    path::{Path, PathBuf},
    sync::{
        mpsc::{channel, RecvTimeoutError},
        Arc, Mutex, Weak,
    },
    time::{Duration, Instant},
};
use tao::event_loop::EventLoopProxy;

pub(super) struct Monitor {
    state: Weak<Mutex<AppState>>,
    proxy: EventLoopProxy<UserEvent>,
    watcher: Option<RecommendedWatcher>,
    parent: Option<PathBuf>,
    ok: bool,
}

impl Monitor {
    pub fn new(state: &Arc<Mutex<AppState>>, proxy: &EventLoopProxy<UserEvent>) -> Self {
        Self {
            state: Arc::downgrade(state),
            proxy: proxy.clone(),
            watcher: None,
            parent: None,
            ok: true,
        }
    }
    pub fn report(&self) {
        let _ = self.proxy.send_event(UserEvent::WatchStatus(self.ok));
    }
    pub fn select(&mut self, path: Option<&Path>) {
        let parent = path.and_then(Path::parent);
        if self.ok && self.parent.as_deref() == parent {
            return;
        }
        // Dropping the old subscription also closes its channel.
        self.watcher = None;
        self.parent = parent.map(Path::to_owned);
        self.ok = true;
        if let Some(dir) = parent {
            match subscribe(dir, self.state.clone(), self.proxy.clone()) {
                Ok(w) => self.watcher = Some(w),
                Err(error) => {
                    eprintln!("File watcher unavailable: {error}");
                    self.ok = false;
                }
            }
        }
        self.report();
    }
    pub fn failed(&mut self) {
        self.ok = false;
    }
}

fn subscribe(
    dir: &Path,
    state: Weak<Mutex<AppState>>,
    proxy: EventLoopProxy<UserEvent>,
) -> notify::Result<RecommendedWatcher> {
    let (tx, rx) = channel();
    let mut watcher = notify::recommended_watcher(tx)?;
    watcher.watch(dir, RecursiveMode::NonRecursive)?;
    let directory = dir.to_path_buf();
    std::thread::spawn(move || {
        let mut pending: Option<(Instant, u64, PathBuf)> = None;
        loop {
            let wait = pending
                .as_ref()
                .map_or(Duration::from_secs(3600), |(end, _, _)| {
                    end.saturating_duration_since(Instant::now())
                });
            match rx.recv_timeout(wait) {
                Ok(Ok(event))
                    if matches!(
                        event.kind,
                        notify::EventKind::Modify(_)
                            | notify::EventKind::Create(_)
                            | notify::EventKind::Remove(_)
                    ) =>
                {
                    if event.paths.iter().any(|p| same_path(p, &directory)) && !directory.is_dir() {
                        let _ = proxy.send_event(UserEvent::WatchStatus(false));
                        break;
                    }
                    let Some(state) = state.upgrade() else { break };
                    let st = state.lock().unwrap();
                    if let Some(path) = &st.current_file {
                        if event.paths.is_empty() || event.paths.iter().any(|p| same_path(p, path))
                        {
                            pending = Some((
                                Instant::now() + Duration::from_millis(150),
                                st.generation,
                                path.clone(),
                            ));
                        }
                    }
                }
                Ok(Ok(_)) => {}
                Ok(Err(err)) => {
                    eprintln!("File watch error: {err}");
                    let _ = proxy.send_event(UserEvent::WatchStatus(false));
                    break;
                }
                Err(RecvTimeoutError::Disconnected) => break,
                Err(RecvTimeoutError::Timeout) => {
                    if let Some((_, generation, path)) = pending.take() {
                        let _ = proxy.send_event(UserEvent::WatchedChange(generation, path));
                    }
                }
            }
        }
    });
    Ok(watcher)
}

fn same_path(a: &Path, b: &Path) -> bool {
    a == b || a.as_os_str().eq_ignore_ascii_case(b.as_os_str())
}
#[test]
fn same_name_in_another_directory_does_not_reload() {
    assert!(!same_path(Path::new("A/x.md"), Path::new("B/x.md")));
    assert!(same_path(Path::new("A/x.md"), Path::new("a/X.md")));
}
