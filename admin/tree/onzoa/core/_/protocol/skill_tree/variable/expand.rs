use std::collections::BTreeMap;

use super::{Variable, VariableScope, Variables, valid_name};

const MAX_REFERENCE_DEPTH: usize = 32;

// References are expanded once. A literal from a runtime path or an escaped
// placeholder must never be scanned again as a new expression.
fn expand(
    input: &str,
    mut lookup: impl FnMut(&str) -> Result<String, String>,
) -> Result<String, String> {
    let mut rest = input;
    let mut result = String::new();
    while let Some((literal, tail)) = rest.split_once("${") {
        if let Some(escaped) = literal.strip_suffix('$') {
            result.push_str(escaped);
            result.push_str("${");
            rest = tail;
        } else {
            result.push_str(literal);
            let (name, after) = tail.split_once('}').ok_or("unterminated variable placeholder")?;
            if !valid_name(name) {
                return Err(format!("invalid variable reference '{name}'"));
            }
            result.push_str(&lookup(name)?);
            rest = after;
        }
        if result.len() > 32767 {
            return Err("expanded variable exceeds 32767 bytes".into());
        }
    }
    result.push_str(rest);
    if result.len() > 32767 {
        return Err("expanded variable exceeds 32767 bytes".into());
    }
    Ok(result)
}

impl VariableScope {
    pub fn resolve(self) -> Result<Variables, String> {
        let mut values = BTreeMap::new();
        let mut stack = Vec::new();
        let mut total = 0;
        for name in self.definitions.keys() {
            self.resolve_one(name, &mut stack, &mut values)?;
            total += values[name].value.len();
            if total > 128 * 1024 {
                return Err("variable values exceed 128 KiB".into());
            }
        }
        Ok(Variables(values))
    }

    fn resolve_one(
        &self,
        name: &str,
        stack: &mut Vec<String>,
        values: &mut BTreeMap<String, Variable>,
    ) -> Result<(), String> {
        if stack.iter().any(|item| item == name) {
            return Err(format!("variable cycle: {} -> {name}", stack.join(" -> ")));
        }
        // A cached variable still contributes its entire longest chain.
        let cached = values.get(name);
        if stack.len() + cached.map_or(1, |v| v.depth) > MAX_REFERENCE_DEPTH {
            return Err(format!("variable reference depth exceeds {MAX_REFERENCE_DEPTH}"));
        }
        if cached.is_some() {
            return Ok(());
        }
        let def = self.definitions.get(name).ok_or_else(|| format!("unknown variable '{name}'"))?;
        let raw = def.value.as_deref().ok_or_else(|| format!("missing value for {name}"))?;
        stack.push(name.into());
        let runtime = def.builtin == Some(true);
        let mut depth = 1;
        let mut value = if runtime {
            raw.to_owned()
        } else {
            expand(raw, |key| {
                self.resolve_one(key, stack, values)?;
                let child = &values[key];
                depth = depth.max(1 + child.depth);
                Ok(child.value.clone())
            })
            .map_err(|e| format!("{} [{name}]: {e}", def.source))?
        };
        stack.pop();
        if !runtime && name.starts_with("ONZOA_") {
            value = value.replace('/', std::path::MAIN_SEPARATOR_STR);
        }
        values.insert(name.into(), Variable {
            value,
            depth,
            expression: (!runtime).then(|| raw.to_owned()),
            description: def.description.clone(),
            source: def.source.clone(),
            export: def.export.unwrap_or(true),
        });
        Ok(())
    }
}

impl Variables {
    pub fn expand_argument(&self, argument: &str) -> Result<String, String> {
        let value = expand(argument, |name| {
            self.0.get(name).map(|item| item.value.clone())
                .ok_or_else(|| format!("unknown variable '{name}' in Skill argument"))
        })?;
        if value.len() > super::super::document::MAXIMUM_ARGUMENT_BYTES {
            return Err("expanded Skill argument is too large".into());
        }
        Ok(value)
    }
}
