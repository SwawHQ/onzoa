use crate::skill_tree::{assert_safe_segment, parse_skill_path};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum SubtreeMode {
    Declared,
    ParentSuccess,
    NoStructure,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum InvocationMethod {
    Node,
    Tree(SubtreeMode),
    Help,
    Var,
    SyncCheck,
    Plan,
}

impl InvocationMethod {
    pub const fn name(self) -> &'static str {
        match self {
            Self::Node => "node",
            Self::Tree(SubtreeMode::Declared) => "tree",
            Self::Tree(SubtreeMode::ParentSuccess) => "tree.parent-success",
            Self::Tree(SubtreeMode::NoStructure) => "tree.no-structure",
            Self::Help => "help",
            Self::Var => "var",
            Self::SyncCheck => "sync/check",
            Self::Plan => "plan",
        }
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct SkillInvocationTarget {
    skill_tree_id: Option<String>,
    skill_path: Option<String>,
    method: InvocationMethod,
}

impl SkillInvocationTarget {
    pub fn parse(value: &str) -> Result<Self, String> {
        // Dispatch through the caller's Core skill, including its pinned tool and Run.
        let value = if value == ".sync" { "core/admin/tool/sync" } else { value };
        if value.is_empty() || value.contains('\\') {
            return Err(format!(
                "Skill invocation target must be a canonical relative path: {value}"
            ));
        }
        let segments: Vec<_> = value.split('/').collect();
        let start = segments
            .iter()
            .position(|part| part.starts_with('.'))
            .unwrap_or(segments.len());
        let (scope, selector) = segments.split_at(start);
        let method = match selector {
            [] => InvocationMethod::Node,
            [".tree"] => InvocationMethod::Tree(SubtreeMode::Declared),
            [".tree.parent-success"] => InvocationMethod::Tree(SubtreeMode::ParentSuccess),
            [".tree.no-structure"] => InvocationMethod::Tree(SubtreeMode::NoStructure),
            [".var"] => InvocationMethod::Var,
            [".sync", "check"] => InvocationMethod::SyncCheck,
            [".help"] => InvocationMethod::Help,
            [".plan"] => InvocationMethod::Plan,
            _ => {
                return Err(format!(
                    "unknown Host invocation method '{}' in Skill invocation target",
                    selector.join("/")
                ));
            }
        };
        let user_scope = matches!(method, InvocationMethod::Var | InvocationMethod::SyncCheck);
        if scope.is_empty() && user_scope {
            return Ok(Self {
                skill_tree_id: None,
                skill_path: None,
                method,
            });
        }
        let Some((&skill_tree_id, segments)) = scope.split_first() else {
            return Err(format!(
                "Skill invocation target must contain a SkillTreeId: {value}"
            ));
        };
        if segments.is_empty() && !user_scope && method != InvocationMethod::Help {
            return Err(format!(
                "Skill invocation target must contain a non-empty SkillPath: {value}"
            ));
        }

        assert_safe_segment(skill_tree_id, "SkillTreeId")?;
        let skill_path = if segments.is_empty() {
            None
        } else {
            let skill_path = segments.join("/");
            parse_skill_path(&skill_path)?;
            Some(skill_path)
        };

        Ok(Self {
            skill_tree_id: Some(skill_tree_id.to_owned()),
            skill_path,
            method,
        })
    }

    pub fn skill_tree_id(&self) -> Option<&str> {
        self.skill_tree_id.as_deref()
    }

    pub fn skill_path(&self) -> Option<&str> {
        self.skill_path.as_deref()
    }

    pub fn method(&self) -> InvocationMethod {
        self.method
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn target_separates_tree_path_and_virtual_method() {
        for (source, path, method) in [
            ("core/helloworld", Some("helloworld"), InvocationMethod::Node),
            (
                "core/release/publish/.tree",
                Some("release/publish"),
                InvocationMethod::Tree(SubtreeMode::Declared),
            ),
            (
                "core/release/publish/.tree.parent-success",
                Some("release/publish"),
                InvocationMethod::Tree(SubtreeMode::ParentSuccess),
            ),
            (
                "core/release/publish/.tree.no-structure",
                Some("release/publish"),
                InvocationMethod::Tree(SubtreeMode::NoStructure),
            ),
            (
                "core/helloworld/.help",
                Some("helloworld"),
                InvocationMethod::Help,
            ),
            ("core/rust/_make", Some("rust/_make"), InvocationMethod::Node),
            ("core/_make/.help", Some("_make"), InvocationMethod::Help),
            ("core/.var", None, InvocationMethod::Var),
            ("core/dev/.var", Some("dev"), InvocationMethod::Var),
            ("core/.help", None, InvocationMethod::Help),
            ("core/.sync/check", None, InvocationMethod::SyncCheck),
            ("core/admin/.sync/check", Some("admin"), InvocationMethod::SyncCheck),
            ("core/a.b/c/.sync/check", Some("a.b/c"), InvocationMethod::SyncCheck),
            (
                "core/helloworld/.plan",
                Some("helloworld"),
                InvocationMethod::Plan,
            ),
        ] {
            let target = SkillInvocationTarget::parse(source).unwrap();
            assert_eq!(target.skill_tree_id(), Some("core"));
            assert_eq!(target.skill_path(), path);
            assert_eq!(target.method(), method);
        }
    }

    #[test]
    fn user_methods_need_no_tree() {
        for (source, method) in [
            (".var", InvocationMethod::Var),
            (".sync/check", InvocationMethod::SyncCheck),
        ] {
            let target = SkillInvocationTarget::parse(source).unwrap();
            assert_eq!(target.method(), method);
            assert_eq!(target.skill_tree_id(), None);
            assert_eq!(target.skill_path(), None);
            assert_eq!(source, format!(".{}", method.name()));
        }
    }

    #[test]
    fn local_sync_is_an_alias_for_the_core_node() {
        assert_eq!(
            SkillInvocationTarget::parse(".sync").unwrap(),
            SkillInvocationTarget::parse("core/admin/tool/sync").unwrap()
        );
    }

    #[test]
    fn invalid_targets_and_unknown_methods_are_rejected() {
        for source in [
            "",
            "helloworld",
            "core",
            "core/.tree",
            "core/.plan",
            ".help",
            ".sync/",
            ".sync/check/core",
            "core/.sync",
            "core/.sync/check/",
            "core/.sync//check",
            "core/.sync/check/.help",
            "core/.sync/verify",
            "core/.sync/Check",
            "core//.sync/check",
            "core/.var/.sync/check",
            "core/.myskill/abc",
            "core/../.sync/check",
            "Core/helloworld",
            "core/Hello",
            "_make/hello",
            "core/_",
            "core/_other",
            "core/_Make",
            "core/rust/.make",
            "core//helloworld",
            "core/helloworld/.retry",
            "core/helloworld/.tree.none",
            "core/helloworld\\.tree",
        ] {
            assert!(SkillInvocationTarget::parse(source).is_err(), "{source}");
        }
    }
}
