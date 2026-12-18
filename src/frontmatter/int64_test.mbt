///|
/// Frontmatter `Int` is the exact signed 64-bit range on every target. The
/// first value past either end is text, never a wrapped or rounded number.
test "integers use the exact signed 64-bit range" {
  for
    (raw, expected) in [
      ("1765929600000", Some(1765929600000L)), // Unix milliseconds
      ("9781234567890", Some(9781234567890L)), // 13-digit ISBN
      ("9007199254740993", Some(9007199254740993L)), // 2^53 + 1, not a double
      ("9223372036854775807", Some(9223372036854775807L)),
      ("-9223372036854775808", Some(-9223372036854775807L - 1L)),
      ("+42", Some(42L)),
      ("9223372036854775808", None),
      ("-9223372036854775809", None),
      ("99999999999999999999", None),
    ] {
    for fence in ["---", "+++"] {
      let separator = if fence == "---" { ": " } else { " = " }
      let fm = @frontmatter.parse(
        fence + "\nvalue" + separator + raw + "\n" + fence + "\n",
      ).unwrap()
      match (fm.fields.get("value"), expected) {
        (Some(FInt(value)), Some(want)) => {
          assert_eq(value, want)
          // Printing gives back the authored digits, without a leading `+`.
          assert_eq(value.to_string(), raw.trim_start(chars="+").to_owned())
        }
        (Some(FStr(text)), None) => assert_eq(text, raw)
        (found, _) => fail("\{raw}: unexpected \{found is None}")
      }
    }
  }
}
