///|
/// Report discovery boundaries, not a recursively enumerated vault inventory.
/// x/fs can classify a child but cannot lstat/realpath it portably. Never read
/// an unconfigured child's directory entries or Markdown bodies here.
fn source_coverage_warnings(
  config : BuildConfig,
  collections : Array[@collections.CollectionDef],
  private_export~ : Bool = false,
) -> Array[@diagnostic.Diagnostic] {
  let roots : Map[String, Bool] = Map([])
  roots.set(public_source_path_key(config.content_dir), true)
  roots.set(public_source_path_key(standalone_dir_for_build(config)), true)
  for collection in collections {
    roots.set(public_source_path_key(collection.content_dir), true)
  }
  let non_source_roots : Map[String, Bool] = Map([])
  for
    root in [
      @strutil.join_path(config.content_dir, static_dir_name(config.site)),
      data_dir_for_build(config),
      templates_dir_for_build(config),
    ] {
    non_source_roots.set(public_source_path_key(root), true)
  }
  // A collection's configured exclusions are deliberate, like the roots above.
  for collection in collections {
    for path in collection.exclude {
      non_source_roots.set(
        public_source_path_key(@strutil.join_path(collection.content_dir, path)),
        true,
      )
    }
  }
  let diagnostics : Array[@diagnostic.Diagnostic] = []
  let seen : Map[String, Bool] = Map([])
  let ordered_roots = roots.keys().collect()
  ordered_roots.sort()
  for root in ordered_roots {
    // A recursive collection covers a root below it unless that root sits in
    // one of the collection's own excluded subtrees.
    if collections.any(c => {
        c.recursive &&
        (
          root == public_source_path_key(c.content_dir) ||
          (
            root.has_prefix(public_source_path_key(c.content_dir) + "/") &&
            !c.exclude.any(path => {
              let excluded = public_source_path_key(
                @strutil.join_path(c.content_dir, path),
              )
              root == excluded || root.has_prefix(excluded + "/")
            })
          )
        )
      }) {
      continue
    }
    if !@fs.path_exists(root) {
      continue
    }
    let children = @files.list_dir(root) catch {
      @fs.IOError(_) => {
        diagnostics.push(
          source_coverage_warning(
            root,
            "cannot inspect configured source directory",
            private_export~,
          ),
        )
        continue
      }
    }
    children.sort()
    for name in children {
      let child = public_source_path_key(@strutil.join_path(root, name))
      // A separately configured source root is inspected in its own iteration.
      // Non-source exemptions only apply at that exact boundary, not below an
      // explicit source root which happens to overlap static/data/templates.
      if roots.contains(child) ||
        non_source_roots.contains(child) ||
        seen.contains(child) {
        continue
      }
      seen.set(child, true)
      let directory = @fs.is_dir(child) catch {
        @fs.IOError(_) => {
          diagnostics.push(
            source_coverage_warning(
              child,
              "cannot classify child entry",
              private_export~,
            ),
          )
          continue
        }
      }
      if directory {
        diagnostics.push(
          source_coverage_warning(
            child,
            "uninspected child directory",
            private_export~,
          ),
        )
      }
    }
  }
  diagnostics
}

///|
fn source_coverage_warning(
  path : String,
  reason : String,
  private_export~ : Bool,
) -> @diagnostic.Diagnostic {
  {
    kind: None,
    severity: @diagnostic.Warning,
    code: Some(
      if private_export {
        "private_source_coverage"
      } else {
        "source_coverage"
      },
    ),
    path: Some(path),
    line: None,
    column: None,
    message: (if private_export { "private " } else { "" }) +
    "source coverage is incomplete: " +
    reason +
    "; nested Markdown may be omitted. This directory is outside recursive collection discovery.",
    note: Some(
      "No child traversal or content read was performed by this coverage check. Configure intended source directories explicitly or enable recursive = true; this is not a complete vault inventory.",
    ),
  }
}

///|
fn lint_warnings(
  diagnostics : Array[@diagnostic.Diagnostic],
) -> Array[@lint.LintWarning] {
  diagnostics
  .filter(d => d.severity == @diagnostic.Warning)
  .map(d => {
    code: d.code.unwrap(),
    path: d.path.unwrap_or(""),
    line: d.line,
    column: d.column,
    message: d.message,
  })
}
