///|
fn title_order_pages(titles : Array[String]) -> Array[@graph.GraphPage] {
  titles.map(title => {
    slug: title,
    title,
    url: "/" + title + "/",
    description: None,
    date: None,
    weight: None,
    content_html: "",
    outgoing: [],
  })
}

///|
test "title sort orders alphabetically, not by length" {
  let titles = [
    "Zed", "apple", "R Books", "Banana", "Apple", "R", "2021-05-04", "Ångström",
  ]
  let pages = title_order_pages(titles)
  @builder.sort_collection_pages(pages, @collections.TitleAsc)
  // Case is ignored first; equal spellings fall back to code units ("A" < "a").
  assert_eq(pages.map(p => p.title), [
    "2021-05-04", "Apple", "apple", "Banana", "R", "R Books", "Zed", "Ångström",
  ])
  let descending = title_order_pages(titles)
  @builder.sort_collection_pages(descending, @collections.TitleDesc)
  assert_eq(descending.map(p => p.title), [
    "Ångström", "Zed", "R Books", "R", "Banana", "apple", "Apple", "2021-05-04",
  ])
}
