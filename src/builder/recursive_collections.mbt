///|
/// Add basename shortcuts only after selection and canonical ownership.
/// Ambiguity markers are resolver metadata, never a route or a suggestion.
fn register_recursive_names(
  collections : Array[CollectionSources],
  index : Map[String, String],
) -> Unit {
  fn add(key : String, url : String) -> Unit {
    match index.get(key) {
      Some(existing) =>
        if existing != url {
          index.set("\u{0}ambiguous:" + key, "")
        }
      None => index.set(key, url)
    }
  }
  for collection in collections {
    if !collection.definition.recursive {
      continue
    }
    for source in collection.sources {
      let url = authored_source_url(collection.definition.name, source.slug)
      // Offer a collection-qualified spelling for top-level basename collisions.
      // If that spelling itself conflicts with a real path, reject it too.
      add(
        @wikilink.lookup_key(
          collection.definition.name + "/" + source.slug + ".md",
        ),
        url,
      )
      add(@slug.filename_to_slug(source.filename), url)
    }
  }
}
