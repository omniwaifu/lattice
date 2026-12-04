///|
let simulation : Ref[@graph.MapSimulation?] = { val: None, }

///|
/// Replacement invalidates first, including on error. One worker owns one map.
#export_name("map_load")
pub fn map_load(source : String) -> String {
  simulation.val = None
  match @graph.prepare_map(source) {
    Ok(value) => {
      simulation.val = Some(value)
      value.metadata()
    }
    Err(message) =>
      Json::object(Map([("error", Json::string(message))])).stringify()
  }
}

///|
#export_name("map_tick")
pub fn map_tick(count : Int32) -> String {
  match simulation.val {
    Some(value) => {
      value.step(count)
      value.snapshot()
    }
    None => "{\"error\":\"MAP_EMPTY: no prepared map\"}"
  }
}

///|
#export_name("map_pin")
pub fn map_pin(index : Int32, x : Double, y : Double) -> Bool {
  match simulation.val {
    Some(value) => value.pin(index, x, y)
    None => false
  }
}

///|
#export_name("map_release")
pub fn map_release(index : Int32) -> Bool {
  match simulation.val {
    Some(value) => value.release(index)
    None => false
  }
}

///|
#export_name("map_reheat")
pub fn map_reheat() -> Unit {
  if simulation.val is Some(value) {
    value.reheat()
  }
}
