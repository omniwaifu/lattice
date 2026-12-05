///|
/// An owned, deterministic force simulation of the already-published graph.
/// Positions, velocities and pins survive ticks; no source discovery happens here.
pub struct MapSimulation {
  nodes : Array[Json]
  links : Array[(Int32, Int32)]
  xs : Array[Double]
  ys : Array[Double]
  vx : Array[Double]
  vy : Array[Double]
  pinned : Array[Bool]
  degree : Array[Int32]
  mut heat : Double
  mut ticks : Int32
}

///|
/// Explicit limits reject the entire graph rather than silently sampling notes.
pub fn prepare_map(source : String) -> Result[MapSimulation, String] {
  if source.length() > 8388608 {
    return Err("MAP_LIMIT: graph text exceeds 8388608 code units")
  }
  let value = @json.parse(source[:]) catch {
    _ => return Err("MAP_INVALID: invalid JSON")
  }
  guard value is Object(fields) &&
    fields.get("nodes") is Some(Array(nodes)) &&
    fields.get("edges") is Some(Array(edges)) else {
    return Err("MAP_INVALID: expected nodes and edges")
  }
  if nodes.length() > 10000 || edges.length() > 50000 {
    return Err("MAP_LIMIT: maximum 10000 notes and 50000 links")
  }
  let indices : Map[String, Int32] = Map([])
  let urls : Map[String, Bool] = Map([])
  let metadata : Array[Json] = []
  for node in nodes {
    guard node is Object(n) &&
      n.get("slug") is Some(String(slug)) &&
      n.get("url") is Some(String(url)) &&
      n.get("title") is Some(String(title)) else {
      return Err("MAP_INVALID: malformed note")
    }
    if slug == "" || url == "" || indices.contains(slug) || urls.contains(url) {
      return Err("MAP_INVALID: empty or duplicate note identity")
    }
    indices.set(slug, metadata.length())
    urls.set(url, true)
    let fields = Map([
      ("slug", Json::string(slug)),
      ("url", Json::string(url)),
      ("title", Json::string(title)),
    ])
    // Folder context the build adds when two published notes share a title.
    if n.get("path") is Some(String(path)) {
      fields.set("path", Json::string(path))
    }
    metadata.push(Json::object(fields))
  }
  let links : Array[(Int32, Int32)] = []
  let seen : Map[(Int32, Int32), Bool] = Map([])
  let degree = Array::make(nodes.length(), 0)
  for edge in edges {
    guard edge is Object(e) &&
      e.get("source") is Some(String(source)) &&
      e.get("target") is Some(String(target)) &&
      indices.get(source) is Some(a) &&
      indices.get(target) is Some(b) else {
      return Err("MAP_INVALID: link has an unknown or malformed endpoint")
    }
    // A reciprocal wikilink is one physical spring; self-links exert no force.
    if a != b {
      let pair = if a < b { (a, b) } else { (b, a) }
      if !seen.contains(pair) {
        seen.set(pair, true)
        links.push(pair)
        degree[a] = degree[a] + 1
        degree[b] = degree[b] + 1
      }
    }
  }
  let n = nodes.length()
  let columns = n.to_double().sqrt().to_int() + 1
  let xs : Array[Double] = []
  let ys : Array[Double] = []
  for i = 0; i < n; i = i + 1 {
    // Deterministic, asymmetric grid avoids coincident seeds and random jumps.
    xs.push(
      ((i % columns).to_double() - columns.to_double() / 2.0) * 24.0 +
      (i % 7).to_double(),
    )
    ys.push(
      ((i / columns).to_double() - (n / columns).to_double() / 2.0) * 24.0 +
      (i % 11).to_double(),
    )
  }
  Ok({
    nodes: metadata,
    links,
    xs,
    ys,
    vx: Array::make(n, 0.0),
    vy: Array::make(n, 0.0),
    pinned: Array::make(n, false),
    degree,
    heat: if n == 0 {
      0.0
    } else {
      1.0
    },
    ticks: 0,
  })
}

///|
priv struct ChargeCell {
  members : Array[Int32]
  children : Array[ChargeCell]
  mass : Int32
  cx : Double
  cy : Double
  left : Double
  top : Double
  size : Double
}

///|
/// Bounded subdivision also handles coincident pinned nodes without recursion loops.
fn charge_cell(
  indices : Array[Int32],
  xs : Array[Double],
  ys : Array[Double],
  left : Double,
  top : Double,
  size : Double,
  depth : Int32,
) -> ChargeCell {
  let mut cx = 0.0
  let mut cy = 0.0
  for i in indices {
    cx = cx + xs[i]
    cy = cy + ys[i]
  }
  cx = cx / indices.length().to_double()
  cy = cy / indices.length().to_double()
  let children : Array[ChargeCell] = []
  if indices.length() > 4 && depth < 18 {
    let buckets : Array[Array[Int32]] = [[], [], [], []]
    let half = size / 2.0
    for i in indices {
      let quadrant = (if xs[i] >= left + half { 1 } else { 0 }) +
        (if ys[i] >= top + half { 2 } else { 0 })
      buckets[quadrant].push(i)
    }
    for q = 0; q < 4; q = q + 1 {
      if !buckets[q].is_empty() {
        children.push(
          charge_cell(
            buckets[q],
            xs,
            ys,
            left + (q % 2).to_double() * half,
            top + (q / 2).to_double() * half,
            half,
            depth + 1,
          ),
        )
      }
    }
  }
  {
    members: if children.is_empty() {
      indices
    } else {
      []
    },
    children,
    mass: indices.length(),
    cx,
    cy,
    left,
    top,
    size,
  }
}

///|
fn ChargeCell::force(
  self : ChargeCell,
  i : Int32,
  xs : Array[Double],
  ys : Array[Double],
) -> (Double, Double) {
  let x = xs[i] - self.cx
  let y = ys[i] - self.cy
  let distance = x * x + y * y
  let inside = xs[i] >= self.left &&
    xs[i] <= self.left + self.size &&
    ys[i] >= self.top &&
    ys[i] <= self.top + self.size
  // Barnes–Hut theta 0.8. Never approximate a cell containing the target itself.
  if !inside && self.size * self.size < 0.64 * distance {
    let strength = 180.0 * self.mass.to_double() / (distance + 36.0)
    return (x * strength, y * strength)
  }
  let mut fx = 0.0
  let mut fy = 0.0
  for child in self.children {
    let (dx, dy) = child.force(i, xs, ys)
    fx = fx + dx
    fy = fy + dy
  }
  for j in self.members {
    if i != j {
      let mut x = xs[i] - xs[j]
      let mut y = ys[i] - ys[j]
      if x == 0.0 && y == 0.0 {
        x = if i < j { -0.5 } else { 0.5 }
        y = x
      }
      let strength = 180.0 / (x * x + y * y + 36.0)
      fx = fx + x * strength
      fy = fy + y * strength
    }
  }
  (fx, fy)
}

///|
pub fn MapSimulation::active(self : MapSimulation) -> Bool {
  self.heat >= 0.002 && !self.nodes.is_empty()
}

///|
pub fn MapSimulation::reheat(self : MapSimulation) -> Unit {
  if !self.nodes.is_empty() {
    self.heat = 0.7
  }
}

///|
/// Clamp each call to eight fixed steps so the worker can service input messages.
pub fn MapSimulation::step(self : MapSimulation, count : Int32) -> Unit {
  for step = 0; step < count && step < 8 && self.active(); step = step + 1 {
    let mut left = self.xs[0]
    let mut top = self.ys[0]
    let mut right = left
    let mut bottom = top
    for i = 0; i < self.nodes.length(); i = i + 1 {
      left = left.min(self.xs[i])
      right = right.max(self.xs[i])
      top = top.min(self.ys[i])
      bottom = bottom.max(self.ys[i])
    }
    let tree = charge_cell(
      Array::makei(self.nodes.length(), i => i),
      self.xs,
      self.ys,
      left - 1.0,
      top - 1.0,
      (right - left).max(bottom - top) + 2.0,
      0,
    )
    let dx = Array::make(self.nodes.length(), 0.0)
    let dy = Array::make(self.nodes.length(), 0.0)
    for i = 0; i < self.nodes.length(); i = i + 1 {
      let (fx, fy) = tree.force(i, self.xs, self.ys)
      dx[i] = fx - self.xs[i] * 0.008
      dy[i] = fy - self.ys[i] * 0.008
    }
    for (a, b) in self.links {
      let x = self.xs[b] - self.xs[a]
      let y = self.ys[b] - self.ys[a]
      let distance = (x * x + y * y).sqrt().max(1.0)
      // Degree weighting keeps hubs stable without a tiny global timestep.
      let strength = 0.12 *
        (distance - 65.0) /
        distance /
        self.degree[a].max(self.degree[b]).to_double().sqrt()
      dx[a] = dx[a] + x * strength
      dy[a] = dy[a] + y * strength
      dx[b] = dx[b] - x * strength
      dy[b] = dy[b] - y * strength
    }
    for i = 0; i < self.nodes.length(); i = i + 1 {
      if !self.pinned[i] {
        self.vx[i] = ((self.vx[i] + dx[i] * self.heat) * 0.72)
          .max(-16.0)
          .min(16.0)
        self.vy[i] = ((self.vy[i] + dy[i] * self.heat) * 0.72)
          .max(-16.0)
          .min(16.0)
        self.xs[i] = (self.xs[i] + self.vx[i]).max(-100000.0).min(100000.0)
        self.ys[i] = (self.ys[i] + self.vy[i]).max(-100000.0).min(100000.0)
      }
    }
    self.heat = self.heat * 0.975
    self.ticks = self.ticks + 1
  }
}

///|
pub fn MapSimulation::pin(
  self : MapSimulation,
  index : Int32,
  x : Double,
  y : Double,
) -> Bool {
  if index < 0 ||
    index >= self.nodes.length() ||
    !x.is_finite() ||
    !y.is_finite() ||
    x.abs() > 100000.0 ||
    y.abs() > 100000.0 {
    return false
  }
  self.pinned[index] = true
  self.xs[index] = x
  self.ys[index] = y
  self.vx[index] = 0.0
  self.vy[index] = 0.0
  self.reheat()
  true
}

///|
pub fn MapSimulation::release(self : MapSimulation, index : Int32) -> Bool {
  if index < 0 || index >= self.nodes.length() {
    return false
  }
  self.pinned[index] = false
  self.reheat()
  true
}

///|
/// Frames contain coordinates only; note metadata crosses the worker boundary once.
pub fn MapSimulation::snapshot(self : MapSimulation) -> String {
  let positions : Array[Json] = []
  for i = 0; i < self.nodes.length(); i = i + 1 {
    positions.push(Json::number(self.xs[i]))
    positions.push(Json::number(self.ys[i]))
  }
  Json::object(
    Map([
      ("positions", Json::array(positions)),
      ("active", Json::boolean(self.active())),
      ("ticks", Json::number(self.ticks.to_double())),
    ]),
  ).stringify()
}

///|
pub fn MapSimulation::metadata(self : MapSimulation) -> String {
  Json::object(
    Map([
      ("nodes", Json::array(self.nodes)),
      (
        "edges",
        Json::array(
          self.links.map(pair => {
            Json::array([
              Json::number(pair.0.to_double()),
              Json::number(pair.1.to_double()),
            ])
          }),
        ),
      ),
    ]),
  ).stringify()
}
