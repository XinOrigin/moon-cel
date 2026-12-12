///|
/// Resolves a CEL timezone specifier to seconds east of UTC at the supplied
/// instant. Numeric offsets are fixed; named zones use the embedded IANA
/// tzdb, independently of the host operating system.
pub fn resolve_timezone_offset(
  tz : StringView,
  utc_secs : Int64,
) -> Result[Int64, ChronoError] {
  let s = tz.trim().to_owned()
  match parse_timezone_offset(s) {
    Ok(off) => Ok(off)
    Err(_) => {
      let zone = tzdb_index(s)
      if zone < 0 {
        Err(InvalidTimezone("unsupported timezone specifier: \{s}"))
      } else {
        Ok(tzdb_offset(zone, utc_secs))
      }
    }
  }
}
