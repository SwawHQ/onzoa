use super::*;

const MAXIMUM_DIRECTORIES: usize = 4096;

impl SkillTree {
    /// Visit declarations in the selected scope. A broken declaration is local to
    /// its skill. If the scope cannot be enumerated safely the whole visit fails.
    pub fn visit_skills(
        user_home: &Path,
        tree_id: Option<&str>,
        skill_path: Option<&str>,
        mut visit: impl FnMut(&str, Result<SkillDeclaration, String>) -> Result<(), String>,
    ) -> Result<(), String> {
        let mut remaining = MAXIMUM_DIRECTORIES;
        let mut count = |path: &Path| {
            remaining = remaining.checked_sub(1).ok_or_else(|| {
                format!(
                    "Skill traversal exceeds {MAXIMUM_DIRECTORIES} directories at {}",
                    path.display()
                )
            })?;
            Ok(())
        };
        if let Some(id) = tree_id {
            let tree = Self::open_named(user_home, id)?;
            count(tree.root())?;
            return tree.visit_scope(id, skill_path, &mut count, &mut visit);
        }
        if skill_path.is_some() {
            return Err("SkillPath requires a SkillTreeId".into());
        }

        let directory = trees_directory(user_home)?;
        let mut roots = Vec::new();
        for entry in fs::read_dir(&directory)
            .map_err(|e| format!("cannot enumerate '{}': {e}", directory.display()))?
        {
            let entry = entry.map_err(|e| format!("cannot enumerate Skill trees: {e}"))?;
            let path = entry.path();
            let metadata = fs::symlink_metadata(&path)
                .map_err(|e| format!("cannot inspect '{}': {e}", path.display()))?;
            if metadata.is_file() && !metadata_is_reparse(&metadata) {
                continue;
            }
            count(&path)?;
            assert_regular_directory(&path, "Skill Tree")?;
            let id = entry.file_name().into_string().map_err(|_| "invalid SkillTreeId")?;
            assert_safe_segment(&id, "SkillTreeId")?;
            roots.push((id, path));
        }
        roots.sort_unstable();
        for (id, path) in roots {
            Self::open(path)?.visit_scope(&id, None, &mut count, &mut visit)?;
        }
        Ok(())
    }

    fn visit_scope(
        &self,
        tree_id: &str,
        skill_path: Option<&str>,
        count: &mut impl FnMut(&Path) -> Result<(), String>,
        visit: &mut impl FnMut(&str, Result<SkillDeclaration, String>) -> Result<(), String>,
    ) -> Result<(), String> {
        let (start, name, depth) = match skill_path {
            None => (self.root.clone(), tree_id.to_owned(), 0),
            Some(path) => {
                let parts = parse_skill_path(path)?;
                if parts.len() > MAXIMUM_TREE_DEPTH {
                    return Err(format!("SkillPath exceeds {MAXIMUM_TREE_DEPTH} levels"));
                }
                let start = join_exact_regular_directories_inspecting(
                    &self.root,
                    &parts,
                    "Skill directory",
                    &mut *count,
                )?;
                (start, format!("{tree_id}/{path}"), parts.len())
            }
        };

        let mut pending = vec![(start, name, depth)];
        while let Some((directory, name, depth)) = pending.pop() {
            if depth > MAXIMUM_TREE_DEPTH {
                return Err(format!("Skill Tree exceeds {MAXIMUM_TREE_DEPTH} levels at {name}"));
            }
            assert_regular_directory(&directory, "Skill Tree directory")?;
            let mut children =
                validate_directory_entries(&self.root, &directory, true, &mut *count)?;
            let document = directory.join(SKILL_DOCUMENT_NAME);
            if regular_file_exists(&document, "Skill declaration")? {
                if depth == 0 {
                    return Err(format!("Skill Tree root cannot declare a Skill: {name}"));
                }
                let declaration = parse_skill_declaration(&document).and_then(|declaration| {
                    resolve_script(&directory, &declaration)?;
                    Ok(declaration)
                });
                visit(&name, declaration)?;
            }
            children.sort_unstable();
            for child in children.into_iter().rev() {
                let segment = child.file_name().and_then(|s| s.to_str())
                    .ok_or("invalid Skill Tree directory name")?;
                let child_name = format!("{name}/{segment}");
                pending.push((child, child_name, depth + 1));
            }
        }
        Ok(())
    }
}
