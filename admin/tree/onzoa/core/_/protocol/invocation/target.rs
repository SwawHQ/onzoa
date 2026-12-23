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
        if value.is_empty() || value.contains('\\') {
            return Err(format!(
                "Skill invocation target must be a canonical relative path: {value}"
            ));
        }
        let mut segments: Vec<_> = value.split('/').collect();

        let method = match segments.last().copied() {
            Some(".tree") => {
                segments.pop();
                InvocationMethod::Tree(SubtreeMode::Declared)
            }
            Some(".tree.parent-success") => {
                segments.pop();
                InvocationMethod::Tree(SubtreeMode::ParentSuccess)
            }
            Some(".tree.no-structure") => {
                segments.pop();
                InvocationMethod::Tree(SubtreeMode::NoStructure)
            }
            Some(".var") => {
                segments.pop();
                InvocationMethod::Var
            }
            Some(".help") => {
                segments.pop();
                InvocationMethod::Help
            }
            Some(".plan") => {
                segments.pop();
                InvocationMethod::Plan
            }
            Some(segment) if segment.starts_with('.') => {
                return Err(format!(
                    "unknown Host invocation method '{segment}' in Skill invocation target"
                ));
            }
            _ => InvocationMethod::Node,
        };
        if segments.is_empty() && method == InvocationMethod::Var {
            return Ok(Self {
                skill_tree_id: None,
                skill_path: None,
                method,
            });
        }
        if segments.is_empty() {
            return Err(format!(
                "Skill invocation target must contain a SkillTreeId: {value}"
            ));
        }
        if segments.len() < 2 && !matches!(method, InvocationMethod::Help | InvocationMethod::Var) {
            return Err(format!(
                "Skill invocation target must contain a non-empty SkillPath: {value}"
            ));
        }

        let skill_tree_id = segments.remove(0);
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
    fn user_variable_scope_needs_no_tree() {
        let target = SkillInvocationTarget::parse(".var").unwrap();
        assert_eq!(target.method(), InvocationMethod::Var);
        assert_eq!(target.skill_tree_id(), None);
        assert_eq!(target.skill_path(), None);
    }

    #[test]
    fn invalid_targets_and_unknown_methods_are_rejected() {
        for source in [
            "",
            "helloworld",
            "core",
            "core/.tree",
            "core/.plan",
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
