///|
/// Errors returned while parsing or performing arithmetic on CEL timestamps and durations.
#derive(Eq, Debug)
pub(all) enum ChronoError {
  InvalidTimestamp(String)
  InvalidDuration(String)
  InvalidTimezone(String)
  Overflow(String)
}

///|
/// Minimum legal RFC 3339 / Protobuf timestamp: `0001-01-01T00:00:00Z`.
pub let min_timestamp_seconds : Int64 = -62135596800L

///|
/// Maximum legal RFC 3339 / Protobuf timestamp: `9999-12-31T23:59:59Z`.
pub let max_timestamp_seconds : Int64 = 253402300799L

///|
/// Maximum absolute seconds for Google Protobuf / CEL Duration (~10,000 years).
pub let max_duration_seconds : Int64 = 315576000000L

///|
/// CEL `google.protobuf.Timestamp` (nanosecond precision UTC instant).
#derive(Eq, Debug)
pub(all) struct Timestamp {
  seconds : Int64
  nanos : Int32
}

///|
/// CEL `google.protobuf.Duration` (signed nanosecond precision time span).
#derive(Eq, Debug)
pub(all) struct Duration {
  seconds : Int64
  nanos : Int32
}

///|
fn is_leap_year(year : Int64) -> Bool {
  (year % 4L == 0L && year % 100L != 0L) || year % 400L == 0L
}

///|
fn days_in_month(year : Int64, month : Int64) -> Int64 {
  match month {
    1L | 3L | 5L | 7L | 8L | 10L | 12L => 31L
    4L | 6L | 9L | 11L => 30L
    2L => if is_leap_year(year) { 29L } else { 28L }
    _ => 0L
  }
}

///|
/// Howard Hinnant's O(1) civil-to-days conversion (1970-01-01 = day 0).
fn days_from_civil(year : Int64, month : Int64, day : Int64) -> Int64 {
  let y = if month <= 2L { year - 1L } else { year }
  let era = if y >= 0L { y / 400L } else { (y - 399L) / 400L }
  let yoe = y - era * 400L
  let mp = if month > 2L { month - 3L } else { month + 9L }
  let doy = (153L * mp + 2L) / 5L + day - 1L
  let doe = yoe * 365L + yoe / 4L - yoe / 100L + doy
  era * 146097L + doe - 719468L
}

///|
/// Howard Hinnant's O(1) days-to-civil conversion returning `(year, month 1..12, day 1..31)`.
fn civil_from_days(z_in : Int64) -> (Int64, Int64, Int64) {
  let z = z_in + 719468L
  let era = if z >= 0L { z / 146097L } else { (z - 146096L) / 146097L }
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let y = yoe + era * 400L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = doy - (153L * mp + 2L) / 5L + 1L
  let m = if mp < 10L { mp + 3L } else { mp - 9L }
  let final_y = if m <= 2L { y + 1L } else { y }
  (final_y, m, d)
}

///|
fn floor_div_mod(a : Int64, b : Int64) -> (Int64, Int64) {
  let q = a / b
  let r = a % b
  if r < 0L {
    (q - 1L, r + b)
  } else {
    (q, r)
  }
}

///|
fn parse_fixed_digits(s : String, start : Int32, len : Int32) -> Int64? {
  if start < 0 || len <= 0 || start + len > s.length() {
    return None
  }
  let mut acc = 0L
  for i in 0..<len {
    let c = s[start + i].to_int()
    if c < 48 || c > 57 {
      return None
    }
    acc = acc * 10L + (c - 48).to_int64()
  }
  Some(acc)
}

///|
fn pad_digits(v : Int64, width : Int32) -> String {
  let s = v.to_string()
  if s.length() >= width {
    s
  } else {
    "0".repeat(width - s.length()) + s
  }
}

///|
/// Constructs a validated `Timestamp` strictly without carry normalization
/// (matches `google.protobuf.Timestamp{seconds, nanos}` conformance rules).
pub fn Timestamp::new_strict(
  seconds : Int64,
  nanos : Int32,
) -> Result[Timestamp, ChronoError] {
  if nanos < 0 || nanos >= 1000000000 {
    return Err(Overflow("timestamp nanos out of range [0..999999999]"))
  }
  if seconds < min_timestamp_seconds || seconds > max_timestamp_seconds {
    return Err(Overflow("timestamp seconds out of RFC 3339 range [0001..9999]"))
  }
  Ok({ seconds, nanos, })
}

///|
/// Constructs a validated `Timestamp` from Unix epoch `seconds` and `nanos`.
pub fn Timestamp::new(
  seconds : Int64,
  nanos : Int32,
) -> Result[Timestamp, ChronoError] {
  let mut s = seconds
  let mut n = nanos
  if n >= 1000000000 || n < 0 {
    let (q, r) = floor_div_mod(n.to_int64(), 1000000000L)
    if (q > 0L && s > 9223372036854775807L - q) ||
      (q < 0L && s < -9223372036854775808L - q) {
      return Err(Overflow("timestamp seconds overflow"))
    }
    s = s + q
    n = r.to_int()
  }
  if s < min_timestamp_seconds || s > max_timestamp_seconds {
    return Err(Overflow("timestamp out of RFC 3339 range [0001..9999]"))
  }
  Ok({ seconds: s, nanos: n, })
}

///|
/// Parses an RFC 3339 timestamp string (`YYYY-MM-DDTHH:MM:SS[.frac](Z|+HH:MM|-HH:MM)`).
pub fn Timestamp::parse(raw : StringView) -> Result[Timestamp, ChronoError] {
  let s = raw.to_owned()
  let len = s.length()
  if len < 20 {
    return Err(InvalidTimestamp("timestamp too short: \{s}"))
  }
  if s[4].to_int() != 45 ||
    s[7].to_int() != 45 ||
    (s[10].to_int() != 84 && s[10].to_int() != 116) ||
    s[13].to_int() != 58 ||
    s[16].to_int() != 58 {
    return Err(InvalidTimestamp("invalid RFC 3339 separators: \{s}"))
  }
  let year = match parse_fixed_digits(s, 0, 4) {
    Some(v) => v
    None => return Err(InvalidTimestamp("invalid year in timestamp: \{s}"))
  }
  let month = match parse_fixed_digits(s, 5, 2) {
    Some(v) => v
    None => return Err(InvalidTimestamp("invalid month in timestamp: \{s}"))
  }
  let day = match parse_fixed_digits(s, 8, 2) {
    Some(v) => v
    None => return Err(InvalidTimestamp("invalid day in timestamp: \{s}"))
  }
  let hour = match parse_fixed_digits(s, 11, 2) {
    Some(v) => v
    None => return Err(InvalidTimestamp("invalid hour in timestamp: \{s}"))
  }
  let minute = match parse_fixed_digits(s, 14, 2) {
    Some(v) => v
    None => return Err(InvalidTimestamp("invalid minute in timestamp: \{s}"))
  }
  let second = match parse_fixed_digits(s, 17, 2) {
    Some(v) => v
    None => return Err(InvalidTimestamp("invalid second in timestamp: \{s}"))
  }
  if year < 1L || year > 9999L {
    return Err(InvalidTimestamp("year out of range [1..9999]: \{s}"))
  }
  if month < 1L || month > 12L {
    return Err(InvalidTimestamp("month out of range [1..12]: \{s}"))
  }
  let max_d = days_in_month(year, month)
  if day < 1L || day > max_d {
    return Err(InvalidTimestamp("day out of range for month: \{s}"))
  }
  if hour > 23L || minute > 59L || second > 59L {
    return Err(InvalidTimestamp("time component out of range: \{s}"))
  }
  let mut pos = 19
  let mut nanos = 0
  if pos < len && s[pos].to_int() == 46 {
    pos = pos + 1
    let frac_start = pos
    let mut scale = 100000000
    let mut digits = 0
    while pos < len {
      let c = s[pos].to_int()
      if c < 48 || c > 57 {
        break
      }
      if digits < 9 {
        nanos = nanos + (c - 48) * scale
        scale = scale / 10
      }
      // Digits past nanosecond resolution are truncated, matching the reference RFC 3339
      // parsers (cel-go accepts them) instead of rejecting the whole timestamp.
      digits = digits + 1
      pos = pos + 1
    }
    if pos == frac_start {
      return Err(InvalidTimestamp("empty fractional seconds: \{s}"))
    }
  }
  if pos >= len {
    return Err(InvalidTimestamp("missing timezone designator: \{s}"))
  }
  let tz_raw = s[pos:len].to_owned()
  let tz_offset_secs = if tz_raw == "Z" || tz_raw == "z" {
    0L
  } else if tz_raw.length() == 6 &&
    (tz_raw[0].to_int() == 43 || tz_raw[0].to_int() == 45) {
    match parse_timezone_offset(tz_raw) {
      Ok(off) => off
      Err(_) => return Err(InvalidTimestamp("invalid timezone offset: \{s}"))
    }
  } else {
    return Err(InvalidTimestamp("invalid RFC 3339 timezone designator: \{s}"))
  }
  let days = days_from_civil(year, month, day)
  let total_secs = days * 86400L +
    hour * 3600L +
    minute * 60L +
    second -
    tz_offset_secs
  Timestamp::new(total_secs, nanos)
}

///|
/// Parses a CEL fixed timezone offset specifier (`"UTC"`, `"Z"`, `"+HH:MM"`, `"-HH:MM"`, or `"HH:MM"` per `cel-spec`).
pub fn parse_timezone_offset(tz : StringView) -> Result[Int64, ChronoError] {
  let s = tz.to_owned()
  if s == "Z" || s == "z" || s == "UTC" || s == "GMT" || s == "Etc/UTC" {
    return Ok(0L)
  }
  if s.length() == 5 && s[2].to_int() == 58 {
    let hh = match parse_fixed_digits(s, 0, 2) {
      Some(v) if v <= 23L => v
      _ => return Err(InvalidTimezone("invalid timezone hour: \{s}"))
    }
    let mm = match parse_fixed_digits(s, 3, 2) {
      Some(v) if v <= 59L => v
      _ => return Err(InvalidTimezone("invalid timezone minute: \{s}"))
    }
    return Ok(hh * 3600L + mm * 60L)
  }
  if s.length() != 6 {
    return Err(InvalidTimezone("unsupported timezone specifier: \{s}"))
  }
  let sign_ch = s[0].to_int()
  let sign = if sign_ch == 43 {
    1L
  } else if sign_ch == 45 {
    -1L
  } else {
    return Err(InvalidTimezone("timezone offset must start with + or -: \{s}"))
  }
  if s[3].to_int() != 58 {
    return Err(InvalidTimezone("timezone offset missing ':': \{s}"))
  }
  let hh = match parse_fixed_digits(s, 1, 2) {
    Some(v) if v <= 23L => v
    _ => return Err(InvalidTimezone("invalid timezone hour: \{s}"))
  }
  let mm = match parse_fixed_digits(s, 4, 2) {
    Some(v) if v <= 59L => v
    _ => return Err(InvalidTimezone("invalid timezone minute: \{s}"))
  }
  Ok(sign * (hh * 3600L + mm * 60L))
}

///|
/// Formats a `Timestamp` as canonical RFC 3339 UTC (`YYYY-MM-DDTHH:MM:SS[.frac]Z`).
pub fn Timestamp::format(self : Timestamp) -> String {
  let (days, sec_of_day) = floor_div_mod(self.seconds, 86400L)
  let (y, m, d) = civil_from_days(days)
  let hh = sec_of_day / 3600L
  let mm = sec_of_day % 3600L / 60L
  let ss = sec_of_day % 60L
  let base = pad_digits(y, 4) +
    "-" +
    pad_digits(m, 2) +
    "-" +
    pad_digits(d, 2) +
    "T" +
    pad_digits(hh, 2) +
    ":" +
    pad_digits(mm, 2) +
    ":" +
    pad_digits(ss, 2)
  if self.nanos == 0 {
    base + "Z"
  } else {
    let frac = pad_digits(self.nanos.to_int64(), 9)
    let mut end = 9
    while end > 0 && frac[end - 1].to_int() == 48 {
      end = end - 1
    }
    base + "." + frac[0:end].to_owned() + "Z"
  }
}

///|
/// Compares two timestamps chronologically (`-1`, `0`, or `1`).
pub fn Timestamp::compare(self : Timestamp, other : Timestamp) -> Int32 {
  if self.seconds < other.seconds {
    -1
  } else if self.seconds > other.seconds {
    1
  } else if self.nanos < other.nanos {
    -1
  } else if self.nanos > other.nanos {
    1
  } else {
    0
  }
}

///|
fn Timestamp::shifted_components(
  self : Timestamp,
  tz : StringView?,
) -> Result[(Int64, Int64, Int64, Int64, Int64, Int64, Int64), ChronoError] {
  let off = match tz {
    None => 0L
    Some(spec) =>
      match resolve_timezone_offset(spec, self.seconds) {
        Ok(o) => o
        Err(e) => return Err(e)
      }
  }
  let (days, sec_of_day) = floor_div_mod(self.seconds + off, 86400L)
  let (y, m, d) = civil_from_days(days)
  let hh = sec_of_day / 3600L
  let mm = sec_of_day % 3600L / 60L
  let ss = sec_of_day % 60L
  Ok((y, m, d, hh, mm, ss, days))
}

///|
/// Returns the 4-digit year (`getFullYear`).
pub fn Timestamp::get_full_year(
  self : Timestamp,
  tz? : StringView,
) -> Result[Int64, ChronoError] {
  match self.shifted_components(tz) {
    Ok((y, _, _, _, _, _, _)) => Ok(y)
    Err(e) => Err(e)
  }
}

///|
/// Returns the 0-based month (`0..11`, matching `cel-spec` `getMonth`).
pub fn Timestamp::get_month(
  self : Timestamp,
  tz? : StringView,
) -> Result[Int64, ChronoError] {
  match self.shifted_components(tz) {
    Ok((_, m, _, _, _, _, _)) => Ok(m - 1L)
    Err(e) => Err(e)
  }
}

///|
/// Returns the 1-based day of month (`1..31`, matching `cel-spec` `getDate`).
pub fn Timestamp::get_date(
  self : Timestamp,
  tz? : StringView,
) -> Result[Int64, ChronoError] {
  match self.shifted_components(tz) {
    Ok((_, _, d, _, _, _, _)) => Ok(d)
    Err(e) => Err(e)
  }
}

///|
/// Returns the 0-based day of month (`0..30`, matching `cel-spec` `getDayOfMonth`).
pub fn Timestamp::get_day_of_month(
  self : Timestamp,
  tz? : StringView,
) -> Result[Int64, ChronoError] {
  match self.shifted_components(tz) {
    Ok((_, _, d, _, _, _, _)) => Ok(d - 1L)
    Err(e) => Err(e)
  }
}

///|
/// Returns the 0-based day of year (`0..365`, matching `cel-spec` `getDayOfYear`).
pub fn Timestamp::get_day_of_year(
  self : Timestamp,
  tz? : StringView,
) -> Result[Int64, ChronoError] {
  match self.shifted_components(tz) {
    Ok((y, _, _, _, _, _, days)) => Ok(days - days_from_civil(y, 1L, 1L))
    Err(e) => Err(e)
  }
}

///|
/// Returns the day of week (`0 = Sunday .. 6 = Saturday`, matching `cel-spec` `getDayOfWeek`).
pub fn Timestamp::get_day_of_week(
  self : Timestamp,
  tz? : StringView,
) -> Result[Int64, ChronoError] {
  match self.shifted_components(tz) {
    Ok((_, _, _, _, _, _, days)) => {
      // 1970-01-01 was Thursday (4)
      let (_, dow) = floor_div_mod(days + 4L, 7L)
      Ok(dow)
    }
    Err(e) => Err(e)
  }
}

///|
/// Returns the hour component (`0..23`, matching `cel-spec` `getHours`).
pub fn Timestamp::get_hours(
  self : Timestamp,
  tz? : StringView,
) -> Result[Int64, ChronoError] {
  match self.shifted_components(tz) {
    Ok((_, _, _, hh, _, _, _)) => Ok(hh)
    Err(e) => Err(e)
  }
}

///|
/// Returns the minute component (`0..59`, matching `cel-spec` `getMinutes`).
pub fn Timestamp::get_minutes(
  self : Timestamp,
  tz? : StringView,
) -> Result[Int64, ChronoError] {
  match self.shifted_components(tz) {
    Ok((_, _, _, _, mm, _, _)) => Ok(mm)
    Err(e) => Err(e)
  }
}

///|
/// Returns the second component (`0..59`, matching `cel-spec` `getSeconds`).
pub fn Timestamp::get_seconds(
  self : Timestamp,
  tz? : StringView,
) -> Result[Int64, ChronoError] {
  match self.shifted_components(tz) {
    Ok((_, _, _, _, _, ss, _)) => Ok(ss)
    Err(e) => Err(e)
  }
}

///|
/// Returns the millisecond component within the second (`0..999`, matching `cel-spec` `getMilliseconds`).
pub fn Timestamp::get_milliseconds(
  self : Timestamp,
  tz? : StringView,
) -> Result[Int64, ChronoError] {
  match tz {
    None => Ok((self.nanos / 1000000).to_int64())
    Some(spec) =>
      match resolve_timezone_offset(spec, self.seconds) {
        Ok(_) => Ok((self.nanos / 1000000).to_int64())
        Err(e) => Err(e)
      }
  }
}

///|
/// Constructs a validated `Duration` strictly without carry normalization
/// (matches `google.protobuf.Duration{seconds, nanos}` conformance rules).
pub fn Duration::new_strict(
  seconds : Int64,
  nanos : Int32,
) -> Result[Duration, ChronoError] {
  if nanos <= -1000000000 || nanos >= 1000000000 {
    return Err(Overflow("duration nanos out of range [-999999999..999999999]"))
  }
  if seconds < -max_duration_seconds || seconds > max_duration_seconds {
    return Err(Overflow("duration seconds out of Protobuf range"))
  }
  if (seconds > 0L && nanos < 0) || (seconds < 0L && nanos > 0) {
    return Err(
      InvalidDuration("duration seconds and nanos must have matching signs"),
    )
  }
  Ok({ seconds, nanos, })
}

///|
/// Normalizes and validates a signed `Duration`.
pub fn Duration::new(
  seconds : Int64,
  nanos : Int32,
) -> Result[Duration, ChronoError] {
  let mut s = seconds
  let mut n = nanos.to_int64()
  let carry = n / 1000000000L
  n = n % 1000000000L
  if (carry > 0L && s > 9223372036854775807L - carry) ||
    (carry < 0L && s < -9223372036854775808L - carry) {
    return Err(Overflow("duration seconds overflow"))
  }
  s = s + carry
  if s > 0L && n < 0L {
    s = s - 1L
    n = n + 1000000000L
  } else if s < 0L && n > 0L {
    s = s + 1L
    n = n - 1000000000L
  }
  if s < -max_duration_seconds || s > max_duration_seconds {
    return Err(Overflow("duration out of Protobuf range"))
  }
  Ok({ seconds: s, nanos: n.to_int(), })
}

///|
/// Parses a CEL/Go duration string (e.g. `"1h30m"`, `"-2.5s"`, `"500ms"`, `"100us"`, `"42ns"`).
pub fn Duration::parse(raw : StringView) -> Result[Duration, ChronoError] {
  parse_duration(raw, allow_trailing_dot=false)
}

///|
/// Parses the CEL duration(string) overload, which also accepts Go's "1.s" form.
pub fn Duration::parse_cel(raw : StringView) -> Result[Duration, ChronoError] {
  parse_duration(raw, allow_trailing_dot=true)
}

///|
fn parse_duration(
  raw : StringView,
  allow_trailing_dot~ : Bool,
) -> Result[Duration, ChronoError] {
  let s = raw.to_owned()
  let len = s.length()
  if len == 0 {
    return Err(InvalidDuration("empty duration string"))
  }
  let mut pos = 0
  let mut neg = false
  if s[pos].to_int() == 45 {
    neg = true
    pos = pos + 1
  } else if s[pos].to_int() == 43 {
    pos = pos + 1
  }
  if pos >= len {
    return Err(InvalidDuration("missing duration value: \{s}"))
  }
  if s[pos:len].to_owned() == "0" {
    return Ok({ seconds: 0L, nanos: 0, })
  }
  let mut total_secs = 0L
  let mut total_nanos = 0L
  let mut saw_part = false
  while pos < len {
    saw_part = true
    // Parse integer part
    let int_start = pos
    let mut int_val = 0L
    while pos < len {
      let c = s[pos].to_int()
      if c < 48 || c > 57 {
        break
      }
      let d = (c - 48).to_int64()
      if int_val > (9223372036854775807L - d) / 10L {
        return Err(Overflow("duration component overflow: \{s}"))
      }
      int_val = int_val * 10L + d
      pos = pos + 1
    }
    let has_int = pos > int_start
    // Parse optional fractional part (up to 15 digits so sub-ns of hours is preserved without Int64 overflow)
    let mut frac_val = 0L
    let mut frac_scale = 1L
    let mut has_frac = false
    if pos < len && s[pos].to_int() == 46 {
      pos = pos + 1
      let frac_start = pos
      while pos < len {
        let c = s[pos].to_int()
        if c < 48 || c > 57 {
          break
        }
        if frac_scale < 1000000000000000L {
          frac_val = frac_val * 10L + (c - 48).to_int64()
          frac_scale = frac_scale * 10L
        }
        pos = pos + 1
      }
      has_frac = pos > frac_start
      if !has_frac && !allow_trailing_dot {
        return Err(InvalidDuration("expected number in duration: \{s}"))
      }
    }
    if !has_int && !has_frac {
      return Err(InvalidDuration("expected number in duration: \{s}"))
    }
    // Parse unit
    let unit_start = pos
    while pos < len {
      let c = s[pos].to_int()
      if (c >= 48 && c <= 57) || c == 46 {
        break
      }
      pos = pos + 1
    }
    if pos == unit_start {
      return Err(InvalidDuration("missing unit in duration: \{s}"))
    }
    let unit = s[unit_start:pos].to_owned()
    let (unit_secs, unit_nanos) = match unit {
      "h" => (3600L, 0L)
      "m" => (60L, 0L)
      "s" => (1L, 0L)
      "ms" => (0L, 1000000L)
      "us" | "µs" | "μs" => (0L, 1000L)
      "ns" => (0L, 1L)
      _ => return Err(InvalidDuration("unknown duration unit '\{unit}': \{s}"))
    }
    if unit_secs > 0L {
      if int_val > max_duration_seconds / unit_secs {
        return Err(Overflow("duration overflow: \{s}"))
      }
      let add_s = int_val * unit_secs
      let frac_total_ns = if frac_scale <= 1000000000L {
        frac_val * (unit_secs * (1000000000L / frac_scale))
      } else {
        frac_val * unit_secs / (frac_scale / 1000000000L)
      }
      total_secs = total_secs + add_s + frac_total_ns / 1000000000L
      total_nanos = total_nanos + frac_total_ns % 1000000000L
    } else {
      // Sub-second unit
      let sub_per_sec = 1000000000L / unit_nanos
      let add_s = int_val / sub_per_sec
      let rem_units = int_val % sub_per_sec
      let (sub_frac_val, sub_frac_scale) = if frac_scale > 1000000000L {
        (frac_val / (frac_scale / 1000000000L), 1000000000L)
      } else {
        (frac_val, frac_scale)
      }
      let add_ns = rem_units * unit_nanos +
        sub_frac_val * unit_nanos / sub_frac_scale
      total_secs = total_secs + add_s + add_ns / 1000000000L
      total_nanos = total_nanos + add_ns % 1000000000L
    }
    total_secs = total_secs + total_nanos / 1000000000L
    total_nanos = total_nanos % 1000000000L
    if total_secs > max_duration_seconds {
      return Err(Overflow("duration exceeds Protobuf limit: \{s}"))
    }
  }
  if !saw_part {
    return Err(InvalidDuration("invalid duration: \{s}"))
  }
  if neg {
    Duration::new(-total_secs, (-total_nanos).to_int())
  } else {
    Duration::new(total_secs, total_nanos.to_int())
  }
}

///|
/// Formats a `Duration` as canonical CEL seconds string (e.g. `"3600s"`, `"-1.5s"`).
pub fn Duration::format(self : Duration) -> String {
  let neg = self.seconds < 0L || self.nanos < 0
  let abs_s = if self.seconds < 0L { -self.seconds } else { self.seconds }
  let abs_n = if self.nanos < 0 { -self.nanos } else { self.nanos }
  let prefix = if neg { "-" } else { "" }
  if abs_n == 0 {
    prefix + abs_s.to_string() + "s"
  } else {
    let frac = pad_digits(abs_n.to_int64(), 9)
    let mut end = 9
    while end > 0 && frac[end - 1].to_int() == 48 {
      end = end - 1
    }
    prefix + abs_s.to_string() + "." + frac[0:end].to_owned() + "s"
  }
}

///|
/// Compares two durations (`-1`, `0`, or `1`).
pub fn Duration::compare(self : Duration, other : Duration) -> Int32 {
  if self.seconds < other.seconds {
    -1
  } else if self.seconds > other.seconds {
    1
  } else if self.nanos < other.nanos {
    -1
  } else if self.nanos > other.nanos {
    1
  } else {
    0
  }
}

///|
/// Adds a `Duration` to a `Timestamp` with overflow checking.
pub fn Timestamp::add_duration(
  self : Timestamp,
  d : Duration,
) -> Result[Timestamp, ChronoError] {
  let s = self.seconds + d.seconds
  let n = self.nanos + d.nanos
  Timestamp::new(s, n)
}

///|
/// Subtracts a `Duration` from a `Timestamp` with overflow checking.
pub fn Timestamp::sub_duration(
  self : Timestamp,
  d : Duration,
) -> Result[Timestamp, ChronoError] {
  let s = self.seconds - d.seconds
  let n = self.nanos - d.nanos
  Timestamp::new(s, n)
}

///|
/// Computes the signed `Duration` `self - other`.
pub fn Timestamp::sub_timestamp(
  self : Timestamp,
  other : Timestamp,
) -> Result[Duration, ChronoError] {
  Duration::new(self.seconds - other.seconds, self.nanos - other.nanos)
}

///|
/// Adds two durations with overflow checking.
pub fn Duration::add(
  self : Duration,
  other : Duration,
) -> Result[Duration, ChronoError] {
  Duration::new(self.seconds + other.seconds, self.nanos + other.nanos)
}

///|
/// Subtracts `other` from `self` with overflow checking.
pub fn Duration::sub(
  self : Duration,
  other : Duration,
) -> Result[Duration, ChronoError] {
  Duration::new(self.seconds - other.seconds, self.nanos - other.nanos)
}

///|
/// Negates a duration.
pub fn Duration::neg(self : Duration) -> Result[Duration, ChronoError] {
  Duration::new(-self.seconds, -self.nanos)
}

///|
/// Returns total truncated hours (`cel-spec` `duration.getHours()`).
pub fn Duration::get_hours(self : Duration) -> Int64 {
  self.seconds / 3600L
}

///|
/// Returns total truncated minutes (`cel-spec` `duration.getMinutes()`).
pub fn Duration::get_minutes(self : Duration) -> Int64 {
  self.seconds / 60L
}

///|
/// Returns total truncated seconds (`cel-spec` `duration.getSeconds()`).
pub fn Duration::get_seconds(self : Duration) -> Int64 {
  self.seconds
}

///|
/// Returns the millisecond component (`cel-spec` v0.26.0 `duration.getMilliseconds()`,
/// `-999..999`).
///
/// Unlike `getHours`/`getMinutes`/`getSeconds`, which report the whole span, the cel-spec
/// corpus pins this getter to the sub-second component
/// (`timestamps/duration_converters/get_milliseconds`: `123.321s` -> `321`). cel-go v0.33
/// returns the total span here; the corpus is the scoring reference, so it wins and the
/// difference is recorded in `scripts/reference_vectors.json`.
pub fn Duration::get_milliseconds(self : Duration) -> Int64 {
  (self.nanos / 1000000).to_int64()
}
