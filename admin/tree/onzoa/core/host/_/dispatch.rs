use std::ffi::{OsStr, OsString};
use std::path::{Path, PathBuf};

use onzoa_protocol::{InstalledTools, ResolvedToolRelease, SkillDeclaration, SkillTree, VariableScope};

pub(crate) const PLATFORM_TARGET_ID: &str = "x86_64-pc-windows-msvc";

#[derive(Debug)]
pub(crate) struct PreparedToolCall {
    executable: PathBuf,
    arguments: Vec<OsString>,
    fixed_count: usize,
    environment: Vec<(String, Option<String>)>,
    working_directory: PathBuf,
    tool: String,
    version: String,
    platform_target_id: String,
    executable_name: String,
    executable_length: u64,
    declared_inventory_sha256: String,
}

impl PreparedToolCall {
    #[cfg(test)]
    pub(crate) fn for_test(
        executable: PathBuf,
        arguments: Vec<OsString>,
        working_directory: PathBuf,
    ) -> Self {
        Self {
            executable,
            arguments,
            fixed_count: 0,
            environment: Vec::new(),
            working_directory,
            tool: "onzoa/test/probe".to_owned(),
            version: "1.0.0".to_owned(),
            platform_target_id: PLATFORM_TARGET_ID.to_owned(),
            executable_name: "probe.exe".to_owned(),
            executable_length: 0,
            declared_inventory_sha256: "0".repeat(64),
        }
    }

    pub(crate) fn bind_variables(
        &mut self,
        home: &Path,
        caller_cwd: &str,
        tree_id: &str,
        path: &str,
        run_id: &str,
    ) -> Result<(), String> {
        let variables = VariableScope::load(
            home, caller_cwd, Some(tree_id), Some(path), Some(run_id),
        )?.resolve()?;
        // Script paths and caller arguments are opaque, including non-Unicode UTF-16.
        for arg in &mut self.arguments[..self.fixed_count] {
            let literal = arg.to_str().ok_or("invalid fixed Skill argument")?;
            *arg = variables.expand_argument(literal)?.into();
        }
        self.environment = variables
            .0
            .into_iter()
            .map(|(key, item)| (key, item.export.then_some(item.value)))
            .collect();
        Ok(())
    }

    pub(crate) fn environment(&self) -> &[(String, Option<String>)] {
        &self.environment
    }

    pub(crate) fn executable(&self) -> &Path {
        &self.executable
    }

    pub(crate) fn arguments(&self) -> impl Iterator<Item = &OsStr> {
        self.arguments.iter().map(OsString::as_os_str)
    }

    pub(crate) fn working_directory(&self) -> &Path {
        &self.working_directory
    }

    pub(crate) fn set_working_directory(&mut self, value: PathBuf) {
        self.working_directory = value;
    }

    pub(crate) fn tool(&self) -> &str {
        &self.tool
    }

    pub(crate) fn version(&self) -> &str {
        &self.version
    }

    pub(crate) fn platform_target_id(&self) -> &str {
        &self.platform_target_id
    }

    pub(crate) fn executable_name(&self) -> &str {
        &self.executable_name
    }

    pub(crate) fn executable_length(&self) -> u64 {
        self.executable_length
    }

    pub(crate) fn declared_inventory_sha256(&self) -> &str {
        &self.declared_inventory_sha256
    }
}

pub(crate) fn select_tool(
    tools: &InstalledTools,
    declaration: &SkillDeclaration,
) -> Result<ResolvedToolRelease, String> {
    tools.select(
        declaration.tool(),
        declaration.version(),
        PLATFORM_TARGET_ID,
        declaration.executable(),
    )
}

pub(crate) fn prepare_call(
    onzoa_root: &Path,
    user_home: &Path,
    tree_id: &str,
    skill_path: &str,
    dynamic_arguments: impl IntoIterator<Item = OsString>,
) -> Result<PreparedToolCall, String> {
    let skill_tree = SkillTree::open_named(user_home, tree_id)?;
    let node = skill_tree.find(skill_path)?;
    let declaration = node.declaration();
    let tools = InstalledTools::open(onzoa_root)?;
    let release = select_tool(&tools, declaration)?;

    let mut arguments: Vec<OsString> = declaration.arguments().iter().map(OsString::from).collect();
    if let Some(script) = node.script_path() {
        arguments.push(script.as_os_str().to_owned());
    }
    arguments.extend(dynamic_arguments);
    let executable_name = declaration.executable().to_owned();
    Ok(PreparedToolCall {
        executable: release.executable_path().to_owned(),
        arguments,
        fixed_count: declaration.arguments().len(),
        environment: Vec::new(),
        working_directory: release.root().to_owned(),
        tool: release.tool().to_string(),
        version: release.version().to_string(),
        platform_target_id: release.platform_target_id().to_owned(),
        executable_name,
        executable_length: release.executable_length(),
        declared_inventory_sha256: release.declared_inventory_sha256().to_owned(),
    })
}
