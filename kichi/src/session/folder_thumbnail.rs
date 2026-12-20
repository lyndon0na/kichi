//! 目录预览：从目录（或最近的子目录）里挑最多三张图片 / 视频封面。
//!
//! 本地索引命中时只查 SQLite；索引没有候选时做有界的广度优先扫描。
//! 扫描限制目录数、深度和条目数，避免可见目录很多时后台任务把网络打满。

use std::collections::{HashSet, VecDeque};
use std::fs;
use std::sync::{Condvar, Mutex, OnceLock};

use kichi_core::{EntryKind, FileEntry};

use super::{thumbnail_cache, Failure, Session};

const MAX_CANDIDATES: usize = 8;
const MAX_SCANNED_FOLDERS: usize = 12;
const MAX_SCAN_DEPTH: usize = 3;
const MAX_PAGES_PER_FOLDER: usize = 2;
const MAX_SCANNED_ENTRIES: usize = 4096;
const MAX_CONCURRENT_FOLDER_THUMBNAILS: usize = 3;

impl Session {
    /// 为目录找最多三张代表封面；目录里没有视觉媒体时返回空列表。
    pub(crate) fn folder_thumbnails(&self, folder_id: &str) -> Result<Vec<Vec<u8>>, Failure> {
        let _slot = acquire_folder_slot();
        self.folder_thumbnails_inner(folder_id)
    }

    fn folder_thumbnails_inner(&self, folder_id: &str) -> Result<Vec<Vec<u8>>, Failure> {
        let client = self.drive()?;
        let mut candidates = self
            .tree_index()
            .and_then(|index| {
                index
                    .folder_cover_candidates(folder_id, MAX_CANDIDATES)
                    .ok()
            })
            .unwrap_or_default();

        if candidates.is_empty() {
            candidates = scan_folder_covers(folder_id, |dir_id, page_token| {
                client.list(Some(dir_id), page_token).map_err(Failure::from)
            })?;
        }

        let mut last_error = None;
        let mut images = Vec::new();
        for candidate in candidates {
            if images.len() >= thumbnail_cache::MAX_FOLDER_IMAGES {
                break;
            }
            if let Some(bytes) = cached_thumbnail_bytes(&candidate.id) {
                images.push(bytes);
                continue;
            }

            let url = if candidate.thumbnail_url.trim().is_empty() {
                match client.entry_detail(&candidate.id) {
                    Ok(detail) => detail.thumbnail_url.trim().to_owned(),
                    Err(err) => {
                        last_error = Some(Failure::from(err));
                        continue;
                    }
                }
            } else {
                candidate.thumbnail_url.trim().to_owned()
            };
            if url.is_empty() {
                continue;
            }

            match client.fetch_thumbnail(&url) {
                Ok(bytes) => {
                    let _ = thumbnail_cache::store(&candidate.id, &bytes);
                    images.push(bytes);
                }
                Err(err) => last_error = Some(Failure::from(err)),
            }
        }

        if images.is_empty() {
            return match last_error {
                Some(err) => Err(err),
                None => Ok(images),
            };
        }
        Ok(images)
    }
}

struct FolderThumbnailGate {
    available: Mutex<usize>,
    ready: Condvar,
}

fn folder_thumbnail_gate() -> &'static FolderThumbnailGate {
    static GATE: OnceLock<FolderThumbnailGate> = OnceLock::new();
    GATE.get_or_init(|| FolderThumbnailGate {
        available: Mutex::new(MAX_CONCURRENT_FOLDER_THUMBNAILS),
        ready: Condvar::new(),
    })
}

struct FolderThumbnailSlot;

fn acquire_folder_slot() -> FolderThumbnailSlot {
    let gate = folder_thumbnail_gate();
    let mut available = gate.available.lock().unwrap_or_else(|err| err.into_inner());
    while *available == 0 {
        available = gate
            .ready
            .wait(available)
            .unwrap_or_else(|err| err.into_inner());
    }
    *available -= 1;
    FolderThumbnailSlot
}

impl Drop for FolderThumbnailSlot {
    fn drop(&mut self) {
        let gate = folder_thumbnail_gate();
        let mut available = gate.available.lock().unwrap_or_else(|err| err.into_inner());
        *available += 1;
        gate.ready.notify_one();
    }
}

fn cached_thumbnail_bytes(id: &str) -> Option<Vec<u8>> {
    let path = thumbnail_cache::find(id)?;
    let bytes = fs::read(path).ok()?;
    (!bytes.is_empty() && bytes.len() <= thumbnail_cache::MAX_THUMBNAIL_BYTES).then_some(bytes)
}

fn is_visual_cover(entry: &FileEntry) -> bool {
    entry.kind == EntryKind::File
        && (entry.video
            || kichi_core::is_video_name(&entry.name)
            || kichi_core::is_image_name(&entry.name))
}

fn scan_folder_covers(
    root_id: &str,
    mut list_page: impl FnMut(&str, Option<&str>) -> Result<(Vec<FileEntry>, Option<String>), Failure>,
) -> Result<Vec<FileEntry>, Failure> {
    let mut queue = VecDeque::from([(root_id.to_owned(), 0_usize)]);
    let mut queued = HashSet::from([root_id.to_owned()]);
    let mut scanned_folders = 0;
    let mut scanned_entries = 0;

    while let Some((dir_id, depth)) = queue.pop_front() {
        if scanned_folders >= MAX_SCANNED_FOLDERS {
            break;
        }
        scanned_folders += 1;
        let mut page_token: Option<String> = None;
        let mut candidates = Vec::new();

        for _ in 0..MAX_PAGES_PER_FOLDER {
            let (entries, next) = list_page(&dir_id, page_token.as_deref())?;
            for entry in entries {
                scanned_entries += 1;
                match entry.kind {
                    EntryKind::File if is_visual_cover(&entry) => {
                        candidates.push(entry);
                    }
                    EntryKind::Folder
                        if depth < MAX_SCAN_DEPTH
                            && queued.len() < MAX_SCANNED_FOLDERS
                            && queued.insert(entry.id.clone()) =>
                    {
                        queue.push_back((entry.id, depth + 1));
                    }
                    _ => {}
                }
                if candidates.len() >= MAX_CANDIDATES || scanned_entries >= MAX_SCANNED_ENTRIES {
                    return Ok(candidates);
                }
            }

            page_token = match next {
                Some(token) if !token.trim().is_empty() => Some(token),
                _ => break,
            };
        }

        // 同一层目录已经找到封面时不再下探，保证子目录封面优先来自最近的媒体。
        if !candidates.is_empty() {
            return Ok(candidates);
        }
    }

    Ok(Vec::new())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn folder(id: &str, parent: &str) -> FileEntry {
        FileEntry {
            id: id.to_owned(),
            name: id.to_owned(),
            kind: EntryKind::Folder,
            size: 0,
            created_at: None,
            modified_at: None,
            parent_id: parent.to_owned(),
            md5: None,
            audit_flagged: false,
            starred: false,
            media: false,
            video: false,
            thumbnail_url: String::new(),
        }
    }

    fn file(id: &str, parent: &str, thumbnail_url: &str) -> FileEntry {
        FileEntry {
            id: id.to_owned(),
            name: format!("{id}.jpg"),
            kind: EntryKind::File,
            size: 1,
            created_at: None,
            modified_at: None,
            parent_id: parent.to_owned(),
            md5: None,
            audit_flagged: false,
            starred: false,
            media: false,
            video: false,
            thumbnail_url: thumbnail_url.to_owned(),
        }
    }

    #[test]
    fn nearest_visual_media_wins_and_deeper_folders_are_not_scanned() {
        let mut listed = Vec::new();
        let candidates = scan_folder_covers("root", |dir, page| {
            listed.push(dir.to_owned());
            assert!(page.is_none());
            let entries = match dir {
                "root" => {
                    let mut text = file("text", dir, "");
                    text.name = "notes.txt".to_owned();
                    vec![text, folder("child", dir)]
                }
                "child" => vec![
                    folder("deeper", dir),
                    file("still", dir, "https://thumb/in-child"),
                ],
                other => panic!("不应扫描更深的目录：{other}"),
            };
            Ok((entries, None))
        })
        .expect("扫描目录");

        assert_eq!(listed, vec!["root", "child"]);
        assert_eq!(
            candidates
                .iter()
                .map(|entry| entry.id.as_str())
                .collect::<Vec<_>>(),
            vec!["still"]
        );
    }

    #[test]
    fn scan_reads_a_bounded_number_of_pages_and_skips_deeper_folders() {
        let mut listed = Vec::new();
        let candidates = scan_folder_covers("root", |dir, page| {
            listed.push((dir.to_owned(), page.map(str::to_owned)));
            let entries = match (dir, page) {
                ("root", None) => vec![folder("a", dir), folder("b", dir)],
                ("a", None) => vec![folder("a-child", dir)],
                ("a", Some("a-2")) => vec![file("from-second-page", dir, "u2")],
                ("a", Some("unexpected")) => panic!("目录最多读取两页"),
                ("a-child", _) => panic!("同级 b 尚未扫描时不能进入更深层"),
                other => panic!("意外目录：{other:?}"),
            };
            let next = if dir == "a" && page.is_none() {
                Some("a-2".to_owned())
            } else {
                None
            };
            Ok((entries, next))
        })
        .expect("扫描目录");

        assert_eq!(
            listed,
            vec![
                ("root".to_owned(), None),
                ("a".to_owned(), None),
                ("a".to_owned(), Some("a-2".to_owned())),
            ]
        );
        assert_eq!(candidates.len(), 1);
        assert_eq!(candidates[0].id, "from-second-page");
    }
}
