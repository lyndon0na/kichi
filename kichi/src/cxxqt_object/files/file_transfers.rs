//! 文件页的移动 / 复制写操作。
//!
//! 常规移动先在当前目录乐观移除，复制不动源列表；跨目录粘贴不触碰目标列表，
//! 成功后同时标记源目录与目标目录过期。所有入口都只锁定源条目。

use std::pin::Pin;

use cxx_qt::CxxQtType;
use cxx_qt_lib::{QString, QStringList};

use super::actions::run_in_background;
use super::file_action_lock::FileActionDomain;
use super::file_actions::clean_ids;
use super::file_actions::item_subject;
use super::file_optimistic::is_unconfirmed_create;
use super::qobject;
use crate::session::tree_index::Change;
use crate::session::Failure;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct TransferBehavior {
    remove_optimistically: bool,
    invalidate_source: bool,
}

fn transfer_action(copy: bool) -> &'static str {
    if copy {
        "copy"
    } else {
        "move"
    }
}

fn transfer_behavior(action: &str, pasted: bool) -> TransferBehavior {
    TransferBehavior {
        remove_optimistically: action == "move" && !pasted,
        invalidate_source: pasted && action == "move",
    }
}

fn transfer_source_dir<'a>(current: &'a str, pasted_source: Option<&'a str>) -> &'a str {
    pasted_source.unwrap_or(current).trim()
}

fn same_directory(source: &str, target: &str) -> bool {
    source.trim() == target.trim()
}

fn rejects_same_directory(action: &str, pasted: bool) -> bool {
    action == "move" || !pasted
}

impl qobject::Kichi {
    /// 把条目移动到目标文件夹。空目标 id = 根目录。
    pub fn move_entries(
        mut self: Pin<&mut Self>,
        ids: QStringList,
        target_id: QString,
        target_name: QString,
    ) -> bool {
        self.as_mut()
            .transfer_entries("move", ids, target_id, target_name, None)
    }

    /// 把条目复制到目标文件夹。空目标 id = 根目录。
    pub fn copy_entries(
        mut self: Pin<&mut Self>,
        ids: QStringList,
        target_id: QString,
        target_name: QString,
    ) -> bool {
        self.as_mut()
            .transfer_entries("copy", ids, target_id, target_name, None)
    }

    /// 从显式源目录粘贴条目。目标列表不包含源条目，因此不做乐观移除。
    pub fn paste_entries(
        mut self: Pin<&mut Self>,
        copy: bool,
        ids: QStringList,
        source_id: QString,
        target_id: QString,
        target_name: QString,
    ) -> bool {
        let action = transfer_action(copy);
        self.as_mut().transfer_entries(
            action,
            ids,
            target_id,
            target_name,
            Some(source_id.to_string()),
        )
    }

    /// 移动 / 复制共用的收尾。移动先在源目录移除条目；复制不动源列表。
    fn transfer_entries(
        mut self: Pin<&mut Self>,
        action: &'static str,
        ids: QStringList,
        target_id: QString,
        target_name: QString,
        pasted_source: Option<String>,
    ) -> bool {
        let ids = clean_ids(ids);
        let pasted_source = pasted_source.map(|id| id.trim().to_owned());
        let pasted = pasted_source.is_some();
        let behavior = transfer_behavior(action, pasted);
        let Some(action_id) = self
            .as_mut()
            .begin_file_action(&ids, FileActionDomain::Files)
        else {
            self.as_mut()
                .set_message("相关条目正在处理中，请稍后再移动或复制");
            return false;
        };
        if self.as_ref().rust().listing {
            self.as_mut().fail_file_action(
                action_id,
                action,
                Failure::Other("文件列表正在刷新，请稍后再移动或复制".into()),
            );
            return false;
        }
        if ids.is_empty() {
            self.as_mut().fail_file_action(
                action_id,
                action,
                Failure::Other("没有选中条目".into()),
            );
            return false;
        }
        if ids
            .iter()
            .any(|id| is_unconfirmed_create(self.as_ref().rust(), id))
        {
            self.as_mut().fail_file_action(
                action_id,
                action,
                Failure::Other("文件夹正在同步真实 id，请稍后再移动或复制".into()),
            );
            return false;
        }
        let verb = if action == "move" { "移动" } else { "复制" };
        let target = target_id.to_string().trim().to_owned();
        if is_unconfirmed_create(self.as_ref().rust(), &target) {
            self.as_mut().fail_file_action(
                action_id,
                action,
                Failure::Other("目标文件夹正在同步真实 id，请稍后再试".into()),
            );
            return false;
        }
        let target_label = {
            let name = target_name.to_string();
            let name = name.trim();
            if name.is_empty() {
                "全部文件".to_owned()
            } else {
                name.to_owned()
            }
        };
        let current = self
            .crumbs
            .last()
            .map(|crumb| crumb.id.clone())
            .unwrap_or_default();
        let source = transfer_source_dir(&current, pasted_source.as_deref());
        if same_directory(source, &target) && rejects_same_directory(action, pasted) {
            let message = if pasted {
                "目标就是源文件夹，请选择其它文件夹"
            } else {
                "目标就是当前文件夹，请选择其它文件夹"
            };
            self.as_mut().fail_file_action(
                action_id,
                action,
                Failure::Other(message.into()),
            );
            return false;
        }
        // 目标目录不可能等于一个文件的 id；命中就说明选中的文件夹被移到了自己里面
        if ids.iter().any(|id| id == &target) {
            self.as_mut().fail_file_action(
                action_id,
                action,
                Failure::Other(format!("不能把文件夹{verb}到它自己里面")),
            );
            return false;
        }
        // 索引里有目标父链时直接挡住「移进自己的子孙」；缺链就放行，
        // 让服务端错误冒出来，不能假装成功。
        if !self.index_building {
            if let Some(index) = self.backend.session.tree_index() {
                if !index.is_closed() {
                    match index.target_inside_sources(&target, &ids) {
                        Ok(Some(true)) => {
                            self.as_mut().fail_file_action(
                                action_id,
                                action,
                                Failure::Other(format!(
                                    "不能把文件夹{verb}到它自己或它的子文件夹里"
                                )),
                            );
                            return false;
                        }
                        Ok(_) => {}
                        Err(err) => self
                            .backend
                            .session
                            .record_tree_index_error(format!("本地索引读取失败：{err}")),
                    }
                }
            }
        }

        let subject = item_subject(&ids, self.as_ref().rust().entry_name(&ids[0]));
        if behavior.remove_optimistically
            && !self.as_mut().optimistic_remove_entries(action_id, &ids)
        {
            self.as_mut().fail_file_action(
                action_id,
                action,
                Failure::Other("选中的条目已不在当前列表中".into()),
            );
            return false;
        }
        let session = self.backend.session.clone();
        let target_for_thread = target.clone();
        let target_for_cache = target;
        let source_for_cache = source.to_owned();
        let target_label_for_message = target_label.clone();
        self.as_mut().set_file_action_message(
            action_id,
            &format!("正在{verb}{subject}到「{target_label}」……"),
        );
        run_in_background(
            move || {
                let refs: Vec<&str> = ids.iter().map(String::as_str).collect();
                let parent = (!target_for_thread.is_empty()).then_some(target_for_thread.as_str());
                if action == "move" {
                    session.move_entries(&refs, parent)?;
                    // 只改被移动条目自身的父目录；目标与源目录都标脏。
                    session.write_index(|index| {
                        index.apply_change(Change::Move {
                            ids: &ids,
                            parent_id: &target_for_thread,
                        })
                    });
                } else {
                    // 复制不产生可确定的本地行（副本 id 要等下次列目录），
                    // 目标目录由 mark_file_dir_stale 标脏。
                    session.copy_entries(&refs, parent)?;
                }
                Ok(())
            },
            move |mut qichi, result| match result {
                Ok(()) => {
                    if action == "move" {
                        qichi.as_mut().commit_file_mutation(action_id);
                    }
                    if behavior.invalidate_source {
                        if let Some(source) = pasted_source.as_deref() {
                            qichi.as_mut().mark_file_dir_stale(source);
                        }
                    }
                    // 目标目录里新增了条目；下次进入先显示旧快照，再立即后台校准。
                    qichi.as_mut().mark_file_dir_stale(&target_for_cache);
                    let current = qichi.as_ref().rust().current_dir_id.to_string();
                    let refresh_current = pasted
                        && (current == target_for_cache
                            || (action == "move" && current == source_for_cache));
                    if refresh_current {
                        qichi.as_mut().refresh_files_background();
                    }
                    qichi.as_mut().end_file_action(
                        action_id,
                        action,
                        &format!("已{verb}{subject}到「{target_label_for_message}」"),
                    );
                }
                Err(err) => {
                    if action == "move" {
                        qichi.as_mut().rollback_file_mutation(action_id);
                    }
                    qichi.as_mut().fail_file_action(action_id, action, err);
                }
            },
        );
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn paste_uses_explicit_source_and_does_not_remove_target_rows_optimistically() {
        assert_eq!(transfer_action(false), "move");
        assert_eq!(transfer_action(true), "copy");

        let behavior = transfer_behavior("move", true);
        assert!(!behavior.remove_optimistically);
        assert!(behavior.invalidate_source);
        assert!(!transfer_behavior("copy", true).invalidate_source);

        let current = "target";
        let source = " source ";
        assert_eq!(transfer_source_dir(current, Some(source)), "source");
        assert!(!same_directory(
            transfer_source_dir(current, Some(source)),
            current
        ));
        assert!(same_directory(
            transfer_source_dir(current, Some(" target ")),
            current
        ));
        assert!(
            !rejects_same_directory("copy", true),
            "复制粘贴允许在同一目录生成副本"
        );
        assert!(rejects_same_directory("copy", false));
        assert!(rejects_same_directory("move", true));
    }

    #[test]
    fn regular_transfer_keeps_current_directory_semantics() {
        let move_behavior = transfer_behavior("move", false);
        assert!(move_behavior.remove_optimistically);
        assert!(!move_behavior.invalidate_source);

        let copy_behavior = transfer_behavior("copy", false);
        assert!(!copy_behavior.remove_optimistically);
        assert!(!copy_behavior.invalidate_source);
        assert_eq!(transfer_source_dir(" current ", None), "current");
    }
}
