//! 文件列表缩略图：远程地址留在 Rust，QML 只拿本地 `file://` URI。
//!
//! 列表映射不会带出 `thumbnail_url`；QML 按文件 id 请求，后台下载并写缓存，
//! 完成后通过独立信号回传。同一 id 的并发请求只允许一个。

use std::pin::Pin;
use std::time::{Duration, Instant};

use cxx_qt::CxxQtType;
use cxx_qt_lib::{QString, QStringList};

use super::actions::run_in_background;
use super::qobject;
use crate::session::{thumbnail_cache, Failure};

/// 目录确认没有封面后暂不重复扫描；目录内容变化后下一次程序启动或过期即可重试。
const FOLDER_MISS_TTL: Duration = Duration::from_secs(5 * 60);

#[derive(Debug, PartialEq, Eq)]
enum ThumbnailTarget {
    Remote(String),
    Folder,
}

impl qobject::Kichi {
    /// 已缓存缩略图的本地 URI；没有命中时返回空串。
    pub fn thumbnail_path(&self, id: QString) -> QString {
        let id = id.to_string();
        thumbnail_cache::find(&id)
            .map(|path| QString::from(super::reveal::file_uri(&path).as_str()))
            .unwrap_or_default()
    }

    /// 已缓存目录预览的本地 URI；按卡片从左到右的顺序返回。
    pub fn folder_thumbnail_paths(&self, id: QString) -> QStringList {
        paths_to_uris(&thumbnail_cache::folder_paths(&id.to_string()))
    }

    /// 请求缩略图。缓存命中直接发结果；未命中才启动后台下载。
    pub fn request_thumbnail(mut self: Pin<&mut Self>, id: QString) {
        let id = id.to_string();
        if id.is_empty() {
            return;
        }

        let target = self.thumbnail_target_for(&id);
        let is_folder = target == Some(ThumbnailTarget::Folder);
        if is_folder {
            let paths = self.folder_thumbnail_paths(QString::from(id.as_str()));
            if paths.iter().next().is_some() {
                self.as_mut()
                    .folder_thumbnails_ready(QString::from(id.as_str()), paths);
                return;
            }
        }
        let mut has_legacy_single = false;
        if let Some(path) = thumbnail_cache::find(&id) {
            if is_folder {
                let mut paths = QStringList::default();
                paths.append(QString::from(super::reveal::file_uri(&path).as_str()));
                self.as_mut()
                    .folder_thumbnails_ready(QString::from(id.as_str()), paths);
                has_legacy_single = true;
                // 旧单图先占位；这次请求仍会补成最多三张目录预览。
            } else {
                self.as_mut().thumbnail_ready(
                    QString::from(id.as_str()),
                    QString::from(super::reveal::file_uri(&path).as_str()),
                );
                return;
            }
        }

        if self
            .thumbnail_misses
            .get(&id)
            .is_some_and(|until| Instant::now() < *until)
        {
            if !has_legacy_single {
                self.as_mut().thumbnail_empty(id.as_str(), is_folder);
            }
            return;
        }

        if self.thumbnail_requests.contains(&id) {
            return;
        }

        let Some(target) = target else {
            // 没有可解析目标：明确回空，让 QML 立刻回到原图标。
            if !has_legacy_single {
                self.as_mut().thumbnail_empty(id.as_str(), is_folder);
            }
            return;
        };

        let session = self.backend.session.clone();
        let epoch = self.thumbnail_epoch;
        let request_id = id.clone();
        let result_id = id.clone();
        self.as_mut().rust_mut().thumbnail_requests.insert(id);

        run_in_background(
            move || match target {
                ThumbnailTarget::Remote(url) => {
                    let bytes = session.fetch_thumbnail(&url)?;
                    thumbnail_cache::store(&request_id, &bytes)
                        .map(|path| vec![path])
                        .map_err(Failure::Other)
                }
                ThumbnailTarget::Folder => {
                    let images = session.folder_thumbnails(&request_id)?;
                    if images.is_empty() {
                        Ok(Vec::new())
                    } else {
                        thumbnail_cache::store_folder(&request_id, &images).map_err(Failure::Other)
                    }
                }
            },
            move |mut qichi, result| {
                if qichi.as_ref().rust().thumbnail_epoch != epoch {
                    return;
                }
                let now = Instant::now();
                let (uris, mark_miss) = match result {
                    Ok(paths) if !paths.is_empty() => (
                        paths
                            .iter()
                            .map(|path| super::reveal::file_uri(path))
                            .collect::<Vec<_>>(),
                        false,
                    ),
                    Ok(_) => (Vec::new(), true),
                    Err(_) => (Vec::new(), false),
                };
                {
                    let mut rust = qichi.as_mut().rust_mut();
                    rust.thumbnail_requests.remove(&result_id);
                    if mark_miss {
                        rust.thumbnail_misses.retain(|_, until| *until > now);
                        rust.thumbnail_misses
                            .insert(result_id.clone(), now + FOLDER_MISS_TTL);
                    } else if !uris.is_empty() {
                        rust.thumbnail_misses.remove(&result_id);
                    }
                }
                let id = QString::from(result_id.as_str());
                if is_folder {
                    let mut paths = QStringList::default();
                    for uri in uris {
                        paths.append(QString::from(uri.as_str()));
                    }
                    qichi.as_mut().folder_thumbnails_ready(id, paths);
                } else {
                    let path = uris.first().map(String::as_str).unwrap_or_default();
                    qichi.as_mut().thumbnail_ready(id, QString::from(path));
                }
            },
        );
    }

    fn thumbnail_empty(mut self: Pin<&mut Self>, id: &str, is_folder: bool) {
        let id = QString::from(id);
        if is_folder {
            self.as_mut()
                .folder_thumbnails_ready(id, QStringList::default());
        } else {
            self.as_mut().thumbnail_ready(id, QString::default());
        }
    }

    /// 退出登录时清掉当前账号的在途缩略图请求。
    pub(crate) fn reset_thumbnails(mut self: Pin<&mut Self>) {
        let mut rust = self.as_mut().rust_mut();
        rust.thumbnail_epoch = rust.thumbnail_epoch.wrapping_add(1);
        rust.thumbnail_requests.clear();
        rust.thumbnail_misses.clear();
    }

    /// 先查文件相关列表，再查离线任务产物；文件夹只返回目标类型。
    fn thumbnail_target_for(&self, id: &str) -> Option<ThumbnailTarget> {
        find_thumbnail_target(
            self.entries
                .iter()
                .chain(self.trash_list.iter().map(|entry| &entry.entry))
                .chain(self.search_index.values().map(|hit| &hit.entry))
                .chain(self.library_entries.iter().map(|entry| &entry.entry)),
            id,
        )
        .or_else(|| find_task_thumbnail_target(self.task_list.iter(), id))
    }
}

fn paths_to_uris(paths: &[std::path::PathBuf]) -> QStringList {
    let mut uris = QStringList::default();
    for path in paths {
        uris.append(QString::from(super::reveal::file_uri(path).as_str()));
    }
    uris
}

fn find_thumbnail_target<'a>(
    mut entries: impl Iterator<Item = &'a kichi_core::FileEntry>,
    id: &str,
) -> Option<ThumbnailTarget> {
    let entry = entries.find(|entry| entry.id == id)?;
    if entry.kind == kichi_core::EntryKind::Folder {
        return Some(ThumbnailTarget::Folder);
    }
    let url = entry.thumbnail_url.trim();
    (!url.is_empty()).then(|| ThumbnailTarget::Remote(url.to_owned()))
}

fn find_task_thumbnail_target<'a>(
    mut tasks: impl Iterator<Item = &'a kichi_core::OfflineTask>,
    id: &str,
) -> Option<ThumbnailTarget> {
    let url = tasks
        .find(|task| task.file_id.as_deref() == Some(id))
        .map(|task| task.thumbnail_url.trim().to_owned())
        .filter(|url| !url.is_empty())?;
    Some(ThumbnailTarget::Remote(url))
}

#[cfg(test)]
mod tests {
    use super::*;
    use kichi_core::{EntryKind, FileEntry, OfflineTask, TaskPhase};

    fn entry(id: &str, thumbnail_url: &str) -> FileEntry {
        FileEntry {
            id: id.to_owned(),
            name: "sample.mp4".to_owned(),
            kind: EntryKind::File,
            size: 1,
            created_at: None,
            modified_at: None,
            parent_id: String::new(),
            md5: None,
            audit_flagged: false,
            starred: false,
            media: true,
            video: true,
            thumbnail_url: thumbnail_url.to_owned(),
        }
    }

    fn folder(id: &str) -> FileEntry {
        FileEntry {
            id: id.to_owned(),
            name: "剧集".to_owned(),
            kind: EntryKind::Folder,
            size: 0,
            created_at: None,
            modified_at: None,
            parent_id: String::new(),
            md5: None,
            audit_flagged: false,
            starred: false,
            media: false,
            video: false,
            thumbnail_url: String::new(),
        }
    }

    #[test]
    fn files_need_a_non_empty_thumbnail_url() {
        let entries = [
            entry("has", " https://thumb.example/x "),
            entry("empty", ""),
        ];
        assert_eq!(
            find_thumbnail_target(entries.iter(), "has"),
            Some(ThumbnailTarget::Remote(
                "https://thumb.example/x".to_owned()
            ))
        );
        assert_eq!(find_thumbnail_target(entries.iter(), "empty"), None);
        assert_eq!(find_thumbnail_target(entries.iter(), "missing"), None);
    }

    #[test]
    fn folders_are_resolved_by_their_children() {
        let entries = [folder("folder")];
        assert_eq!(
            find_thumbnail_target(entries.iter(), "folder"),
            Some(ThumbnailTarget::Folder)
        );
    }

    #[test]
    fn offline_task_resource_thumbnail_is_available_by_file_id() {
        let task = OfflineTask {
            id: "task".to_owned(),
            name: "movie.mkv".to_owned(),
            source_url: None,
            phase: TaskPhase::Completed,
            progress: 100,
            message: None,
            created_at: None,
            file_id: Some("file".to_owned()),
            output_parent_id: None,
            file_size: 1,
            kind: Some(EntryKind::File),
            thumbnail_url: " https://thumb.example/task ".to_owned(),
            media: true,
            video: true,
        };
        assert_eq!(
            find_task_thumbnail_target(std::iter::once(&task), "file"),
            Some(ThumbnailTarget::Remote(
                "https://thumb.example/task".to_owned()
            ))
        );
        assert_eq!(
            find_task_thumbnail_target(std::iter::once(&task), "other"),
            None
        );
    }
}
