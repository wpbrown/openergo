use jsonschema_schema::{Schema, SchemaValue, SimpleType, TypeValue};
use schemars::schema_for;
use std::collections::BTreeSet;
use std::fs;
use std::path::Path;

#[allow(dead_code)]
#[path = "../../../client/src/app/config.rs"]
mod client_config;
#[allow(dead_code)]
#[path = "../../../server/src/config.rs"]
mod server_config;

mod docs;
mod nix;

const SERVER_CONFIG_SCHEMA_PATH: &str = "crates/server/config.schema.json";
const CLIENT_CONFIG_SCHEMA_PATH: &str = "crates/client/config.schema.json";
const CONFIG_DOCS_PATH: &str = "docs/config-reference.md";
const CONFIG_NIX_PATH: &str = "nix/config.generated.nix";

#[derive(Clone, Copy)]
enum ConfigTarget {
    Server,
    Client,
}

impl ConfigTarget {
    fn name(self) -> &'static str {
        match self {
            Self::Server => "server",
            Self::Client => "client",
        }
    }

    fn schema_path(self) -> &'static str {
        match self {
            Self::Server => SERVER_CONFIG_SCHEMA_PATH,
            Self::Client => CLIENT_CONFIG_SCHEMA_PATH,
        }
    }
}

pub fn generate_config_schema(
    root: &Path,
    mut args: impl Iterator<Item = String>,
) -> Result<(), String> {
    let mut check = false;
    let mut target = None;
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--check" => check = true,
            "--target" => target = Some(parse_target(args.next())?),
            _ => return Err(format!("unexpected argument {arg:?}")),
        }
    }

    for target in selected_targets(target) {
        write_or_check(
            root,
            target.schema_path(),
            "generate-config-schema",
            check,
            render_config_schema(target)?,
        )?;
    }
    Ok(())
}

pub fn generate_config_docs(root: &Path, args: impl Iterator<Item = String>) -> Result<(), String> {
    write_or_check(
        root,
        CONFIG_DOCS_PATH,
        "generate-config-docs",
        parse_check(args)?,
        docs::render()?,
    )
}

pub fn generate_config_nix(root: &Path, args: impl Iterator<Item = String>) -> Result<(), String> {
    write_or_check(
        root,
        CONFIG_NIX_PATH,
        "generate-config-nix",
        parse_check(args)?,
        nix::render()?,
    )
}

fn parse_check(mut args: impl Iterator<Item = String>) -> Result<bool, String> {
    let check = match args.next().as_deref() {
        None => false,
        Some("--check") => true,
        Some(arg) => return Err(format!("unexpected argument {arg:?}")),
    };
    if args.next().is_some() {
        return Err("too many arguments".to_owned());
    }

    Ok(check)
}

fn write_or_check(
    root: &Path,
    path: &str,
    command: &str,
    check: bool,
    generated: String,
) -> Result<(), String> {
    let output_path = root.join(path);
    if check {
        let current = fs::read_to_string(&output_path)
            .map_err(|err| format!("read {}: {err}", output_path.display()))?;
        if current != generated {
            return Err(format!(
                "{path} is out of date; run `cargo xtask {command}`"
            ));
        }
    } else {
        let parent = output_path
            .parent()
            .ok_or_else(|| format!("{} has no parent directory", output_path.display()))?;
        fs::create_dir_all(parent).map_err(|err| format!("create {}: {err}", parent.display()))?;
        fs::write(&output_path, generated)
            .map_err(|err| format!("write {}: {err}", output_path.display()))?;
    }

    Ok(())
}

fn parse_target(target: Option<String>) -> Result<ConfigTarget, String> {
    match target.as_deref() {
        Some("server") => Ok(ConfigTarget::Server),
        Some("client") => Ok(ConfigTarget::Client),
        Some(target) => Err(format!("unknown config target {target:?}")),
        None => Err("--target requires `server` or `client`".to_owned()),
    }
}

fn selected_targets(target: Option<ConfigTarget>) -> Vec<ConfigTarget> {
    match target {
        Some(target) => vec![target],
        None => vec![ConfigTarget::Server, ConfigTarget::Client],
    }
}

fn render_config_schema(target: ConfigTarget) -> Result<String, String> {
    let schema = match target {
        ConfigTarget::Server => schema_for!(server_config::ConfigFile),
        ConfigTarget::Client => schema_for!(client_config::ConfigFile),
    };
    let mut json = serde_json::to_string_pretty(&schema)
        .map_err(|err| format!("serialize {} config schema: {err}", target.name()))?;
    json.push('\n');
    Ok(json)
}

fn parse_rendered_schema(target: ConfigTarget) -> Result<Schema, String> {
    serde_json::from_str(&render_config_schema(target)?)
        .map_err(|err| format!("parse {} config schema json: {err}", target.name()))
}

fn definition_name(schema: &SchemaValue) -> Option<&str> {
    non_null_schema(schema)
        .as_schema()?
        .ref_
        .as_deref()?
        .strip_prefix("#/$defs/")
}

fn definition_schema<'a>(root: &'a Schema, name: &str) -> Result<&'a Schema, String> {
    root.defs
        .as_ref()
        .and_then(|defs| defs.get(name))
        .and_then(SchemaValue::as_schema)
        .ok_or_else(|| format!("schema definition {name:?} was not found"))
}

fn required_fields(schema: &Schema) -> BTreeSet<String> {
    schema.required_set().iter().cloned().collect()
}

fn resolve_schema<'a>(root: &'a Schema, schema: &'a SchemaValue) -> Result<&'a Schema, String> {
    let schema = non_null_schema(schema);
    let schema = schema
        .as_schema()
        .ok_or_else(|| "expected object schema".to_owned())?;
    let Some(reference) = schema.ref_.as_deref() else {
        return Ok(schema);
    };
    let def_name = reference
        .strip_prefix("#/$defs/")
        .ok_or_else(|| format!("unsupported schema reference {reference:?}"))?;
    root.defs
        .as_ref()
        .and_then(|defs| defs.get(def_name))
        .and_then(SchemaValue::as_schema)
        .ok_or_else(|| format!("schema reference {reference:?} was not found"))
}

fn non_null_schema(schema: &SchemaValue) -> &SchemaValue {
    schema
        .as_schema()
        .and_then(|schema| schema.any_of.as_ref())
        .and_then(|schemas| schemas.iter().find(|schema| !is_null_schema(schema)))
        .unwrap_or(schema)
}

fn is_null_schema(schema: &SchemaValue) -> bool {
    schema
        .as_schema()
        .and_then(|schema| schema.type_.as_ref())
        .is_some_and(type_has_null)
}

fn is_object_schema(schema: &Schema) -> bool {
    schema.type_.as_ref().is_some_and(type_has_object)
}

fn additional_properties_schema(schema: &Schema) -> Option<&SchemaValue> {
    schema
        .additional_properties
        .as_deref()
        .filter(|value| matches!(value, SchemaValue::Schema(_)))
}

fn type_has_null(type_value: &TypeValue) -> bool {
    type_value_contains(type_value, SimpleType::Null)
}

fn type_has_object(type_value: &TypeValue) -> bool {
    type_value_contains(type_value, SimpleType::Object)
}

fn type_value_contains(type_value: &TypeValue, needle: SimpleType) -> bool {
    match type_value {
        TypeValue::Single(kind) => *kind == needle,
        TypeValue::Union(kinds) => kinds.contains(&needle),
    }
}

fn enum_variants(schema: &Schema) -> Option<Vec<(&str, Option<&str>)>> {
    schema
        .one_of
        .as_ref()?
        .iter()
        .map(|variant| {
            let variant = variant.as_schema()?;
            let value = variant.const_.as_ref()?.as_str()?;
            Some((value, variant.description()))
        })
        .collect()
}

fn schema_value_description<'a>(
    root: &'a Schema,
    schema: &'a SchemaValue,
) -> Result<Option<&'a str>, String> {
    if let Some(description) = schema.as_schema().and_then(Schema::description) {
        return Ok(Some(description));
    }
    Ok(resolve_schema(root, schema)?.description())
}

fn normalize_whitespace(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}
