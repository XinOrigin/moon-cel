///|
/// Pure-MoonBit POSIX DST rule for standard IANA timezones (zero external dependencies).
priv struct DstRule {
  std_offset : Int64 // seconds east of UTC
  dst_offset : Int64 // seconds east of UTC during DST (equals std_offset if no DST)
  start_month : Int64 // 1..12 (0 = no DST)
  start_week : Int64 // 1..4 = nth weekday, 5 = last weekday
  start_dow : Int64 // 0 = Sun .. 6 = Sat
  start_day_offset : Int64 // day offset relative to start weekday (e.g. -2 for Fri before last Sun)
  start_secs : Int64 // transition time in seconds (local std time unless utc_trans = true)
  end_month : Int64
  end_week : Int64
  end_dow : Int64
  end_secs : Int64 // transition time in seconds (local dst time unless utc_trans = true)
  utc_trans : Bool // true for EU/UK rules where transitions occur at fixed UTC time
}

///|
fn fixed_tz(offset_secs : Int64) -> DstRule {
  {
    std_offset: offset_secs,
    dst_offset: offset_secs,
    start_month: 0L,
    start_week: 0L,
    start_dow: 0L,
    start_day_offset: 0L,
    start_secs: 0L,
    end_month: 0L,
    end_week: 0L,
    end_dow: 0L,
    end_secs: 0L,
    utc_trans: false,
  }
}

///|
fn us_dst(std_secs : Int64) -> DstRule {
  // 2nd Sun Mar 02:00 local std -> 1st Sun Nov 02:00 local dst
  {
    std_offset: std_secs,
    dst_offset: std_secs + 3600L,
    start_month: 3L,
    start_week: 2L,
    start_dow: 0L,
    start_day_offset: 0L,
    start_secs: 7200L,
    end_month: 11L,
    end_week: 1L,
    end_dow: 0L,
    end_secs: 7200L,
    utc_trans: false,
  }
}

///|
fn eu_dst(std_secs : Int64) -> DstRule {
  // Last Sun Mar 01:00 UTC -> Last Sun Oct 01:00 UTC
  {
    std_offset: std_secs,
    dst_offset: std_secs + 3600L,
    start_month: 3L,
    start_week: 5L,
    start_dow: 0L,
    start_day_offset: 0L,
    start_secs: 3600L,
    end_month: 10L,
    end_week: 5L,
    end_dow: 0L,
    end_secs: 3600L,
    utc_trans: true,
  }
}

///|
fn au_dst(std_secs : Int64) -> DstRule {
  // 1st Sun Oct 02:00 local std -> 1st Sun Apr 03:00 local dst
  {
    std_offset: std_secs,
    dst_offset: std_secs + 3600L,
    start_month: 10L,
    start_week: 1L,
    start_dow: 0L,
    start_day_offset: 0L,
    start_secs: 7200L,
    end_month: 4L,
    end_week: 1L,
    end_dow: 0L,
    end_secs: 10800L,
    utc_trans: false,
  }
}

///|
fn nz_dst(std_secs : Int64) -> DstRule {
  // Last Sun Sep 02:00 local std -> 1st Sun Apr 03:00 local dst
  {
    std_offset: std_secs,
    dst_offset: std_secs + 3600L,
    start_month: 9L,
    start_week: 5L,
    start_dow: 0L,
    start_day_offset: 0L,
    start_secs: 7200L,
    end_month: 4L,
    end_week: 1L,
    end_dow: 0L,
    end_secs: 10800L,
    utc_trans: false,
  }
}

///|
fn egypt_dst(std_secs : Int64) -> DstRule {
  // Last Fri Apr 00:00 local std -> Last Thu Oct 24:00 local dst
  {
    std_offset: std_secs,
    dst_offset: std_secs + 3600L,
    start_month: 4L,
    start_week: 5L,
    start_dow: 5L,
    start_day_offset: 0L,
    start_secs: 0L,
    end_month: 10L,
    end_week: 5L,
    end_dow: 4L,
    end_secs: 86400L,
    utc_trans: false,
  }
}

///|
fn israel_dst(std_secs : Int64) -> DstRule {
  // Friday before last Sun Mar 02:00 local std -> Last Sun Oct 02:00 local dst
  {
    std_offset: std_secs,
    dst_offset: std_secs + 3600L,
    start_month: 3L,
    start_week: 5L,
    start_dow: 0L,
    start_day_offset: -2L,
    start_secs: 7200L,
    end_month: 10L,
    end_week: 5L,
    end_dow: 0L,
    end_secs: 7200L,
    utc_trans: false,
  }
}

///|
fn nth_weekday_day(
  year : Int64,
  month : Int64,
  week : Int64,
  dow : Int64,
) -> Int64 {
  let d0 = days_from_civil(year, month, 1L)
  let (_, dow0) = floor_div_mod(d0 + 4L, 7L)
  let mut day = 1L + (dow - dow0 + 7L) % 7L
  if week < 5L {
    day = day + (week - 1L) * 7L
  } else {
    let max_d = days_in_month(year, month)
    while day + 7L <= max_d {
      day = day + 7L
    }
  }
  day
}

///|
fn eval_dst_rule(rule : DstRule, utc_secs : Int64) -> Int64 {
  if rule.start_month == 0L || rule.std_offset == rule.dst_offset {
    return rule.std_offset
  }
  let (days, _) = floor_div_mod(utc_secs + rule.std_offset, 86400L)
  let (year, _, _) = civil_from_days(days)
  let start_day = nth_weekday_day(
    year,
    rule.start_month,
    rule.start_week,
    rule.start_dow,
  )
  let end_day = nth_weekday_day(
    year,
    rule.end_month,
    rule.end_week,
    rule.end_dow,
  )
  let start_base = (
      days_from_civil(year, rule.start_month, start_day) + rule.start_day_offset
    ) *
    86400L +
    rule.start_secs
  let end_base = days_from_civil(year, rule.end_month, end_day) * 86400L +
    rule.end_secs
  let start_utc = if rule.utc_trans {
    start_base
  } else {
    start_base - rule.std_offset
  }
  let end_utc = if rule.utc_trans {
    end_base
  } else {
    end_base - rule.dst_offset
  }
  let in_dst = if start_utc < end_utc {
    utc_secs >= start_utc && utc_secs < end_utc
  } else {
    utc_secs >= start_utc || utc_secs < end_utc
  }
  if in_dst {
    rule.dst_offset
  } else {
    rule.std_offset
  }
}

///|
fn lookup_iana_rule(name : String) -> DstRule? {
  // Handle Etc/GMT+N and Etc/GMT-N (note POSIX inverted sign convention!)
  if name.has_prefix("Etc/GMT") && name.length() > 7 {
    let rest = name[7:name.length()].to_owned()
    let sign_c = rest[0].to_int()
    if (sign_c == 43 || sign_c == 45) &&
      rest.length() >= 2 &&
      rest.length() <= 3 {
      let digits = rest[1:rest.length()].to_owned()
      match parse_fixed_digits(digits, 0, digits.length()) {
        Some(h) if h <= 14L => {
          let mult = if sign_c == 43 { -1L } else { 1L }
          return Some(fixed_tz(mult * h * 3600L))
        }
        _ => ()
      }
    }
  }
  match name {
    "UTC"
    | "GMT"
    | "Etc/UTC"
    | "Etc/GMT"
    | "Etc/GMT0"
    | "Etc/GMT+0"
    | "Etc/GMT-0"
    | "Etc/Universal"
    | "Etc/Zulu"
    | "Universal"
    | "Zulu"
    | "UCT"
    | "Etc/UCT"
    | "Greenwich"
    | "Atlantic/Reykjavik"
    | "Africa/Accra"
    | "Africa/Abidjan"
    | "Africa/Monrovia" => Some(fixed_tz(0L))
    // North America (US & Canada)
    "US/Eastern"
    | "America/New_York"
    | "America/Detroit"
    | "America/Toronto"
    | "America/Montreal"
    | "America/Indiana/Indianapolis"
    | "Canada/Eastern"
    | "EST5EDT" => Some(us_dst(-18000L))
    "US/Central"
    | "America/Chicago"
    | "America/Winnipeg"
    | "Canada/Central"
    | "CST6CDT" => Some(us_dst(-21600L))
    "US/Mountain"
    | "America/Denver"
    | "America/Edmonton"
    | "America/Boise"
    | "Canada/Mountain"
    | "MST7MDT" => Some(us_dst(-25200L))
    "US/Pacific"
    | "America/Los_Angeles"
    | "America/Vancouver"
    | "America/Tijuana"
    | "Canada/Pacific"
    | "PST8PDT" => Some(us_dst(-28800L))
    "US/Alaska" | "America/Anchorage" | "America/Juneau" =>
      Some(us_dst(-32400L))
    "US/Aleutian" | "America/Adak" => Some(us_dst(-36000L))
    "America/Halifax" | "America/Moncton" | "Canada/Atlantic" =>
      Some(us_dst(-14400L))
    "America/St_Johns" | "Canada/Newfoundland" => Some(us_dst(-12600L))
    "US/Hawaii" | "Pacific/Honolulu" | "HST" => Some(fixed_tz(-36000L))
    "US/Arizona" | "America/Phoenix" | "MST" => Some(fixed_tz(-25200L))
    "EST" => Some(fixed_tz(-18000L))
    // Latin America
    "America/Mexico_City"
    | "America/Guatemala"
    | "America/Costa_Rica"
    | "America/Regina" => Some(fixed_tz(-21600L))
    "America/Bogota" | "America/Lima" | "America/Panama" | "America/Jamaica" =>
      Some(fixed_tz(-18000L))
    "America/Caracas" | "America/La_Paz" | "America/Puerto_Rico" =>
      Some(fixed_tz(-14400L))
    "America/Sao_Paulo"
    | "America/Argentina/Buenos_Aires"
    | "America/Buenos_Aires"
    | "America/Montevideo" => Some(fixed_tz(-10800L))
    // Europe
    "Europe/London"
    | "Europe/Dublin"
    | "Europe/Lisbon"
    | "Europe/Belfast"
    | "GB"
    | "GB-Eire"
    | "Eire"
    | "WET"
    | "Atlantic/Canary" => Some(eu_dst(0L))
    "Europe/Paris"
    | "Europe/Berlin"
    | "Europe/Amsterdam"
    | "Europe/Brussels"
    | "Europe/Madrid"
    | "Europe/Rome"
    | "Europe/Zurich"
    | "Europe/Vienna"
    | "Europe/Prague"
    | "Europe/Warsaw"
    | "Europe/Stockholm"
    | "Europe/Oslo"
    | "Europe/Copenhagen"
    | "Europe/Budapest"
    | "Europe/Belgrade"
    | "Europe/Luxembourg"
    | "CET"
    | "MET" => Some(eu_dst(3600L))
    "Europe/Athens"
    | "Europe/Helsinki"
    | "Europe/Bucharest"
    | "Europe/Sofia"
    | "Europe/Kyiv"
    | "Europe/Kiev"
    | "Europe/Riga"
    | "Europe/Tallinn"
    | "Europe/Vilnius"
    | "Asia/Nicosia"
    | "EET" => Some(eu_dst(7200L))
    "Europe/Moscow"
    | "Europe/Istanbul"
    | "Europe/Minsk"
    | "Asia/Istanbul"
    | "Turkey" => Some(fixed_tz(10800L))
    // Asia & Middle East
    "Asia/Dubai" | "Asia/Muscat" | "Asia/Baku" | "Asia/Tbilisi" =>
      Some(fixed_tz(14400L))
    "Asia/Tehran" | "Iran" => Some(fixed_tz(12600L))
    "Asia/Kabul" => Some(fixed_tz(16200L))
    "Asia/Karachi" | "Asia/Tashkent" | "Asia/Yekaterinburg" | "Asia/Almaty" =>
      Some(fixed_tz(18000L))
    "Asia/Kolkata" | "Asia/Calcutta" | "Asia/Colombo" => Some(fixed_tz(19800L))
    "Asia/Kathmandu" | "Asia/Katmandu" => Some(fixed_tz(20700L))
    "Asia/Dhaka" | "Asia/Omsk" => Some(fixed_tz(21600L))
    "Asia/Yangon" | "Asia/Rangoon" => Some(fixed_tz(23400L))
    "Asia/Bangkok"
    | "Asia/Jakarta"
    | "Asia/Ho_Chi_Minh"
    | "Asia/Saigon"
    | "Asia/Phnom_Penh" => Some(fixed_tz(25200L))
    "Asia/Shanghai"
    | "Asia/Chongqing"
    | "Asia/Hong_Kong"
    | "Asia/Taipei"
    | "Asia/Singapore"
    | "Asia/Kuala_Lumpur"
    | "Asia/Manila"
    | "Asia/Macau"
    | "PRC"
    | "ROC"
    | "Hongkong"
    | "Singapore" => Some(fixed_tz(28800L))
    "Asia/Tokyo" | "Asia/Seoul" | "Japan" | "ROK" => Some(fixed_tz(32400L))
    "Asia/Riyadh" | "Asia/Baghdad" | "Asia/Qatar" | "Asia/Kuwait" =>
      Some(fixed_tz(10800L))
    "Asia/Jerusalem" | "Asia/Tel_Aviv" | "Israel" => Some(israel_dst(7200L))
    // Australia & Pacific
    "Australia/Sydney"
    | "Australia/Melbourne"
    | "Australia/Canberra"
    | "Australia/Hobart"
    | "Australia/NSW"
    | "Australia/Victoria"
    | "Australia/Tasmania" => Some(au_dst(36000L))
    "Australia/Adelaide" | "Australia/South" | "Australia/Broken_Hill" =>
      Some(au_dst(34200L))
    "Australia/Brisbane" | "Australia/Queensland" => Some(fixed_tz(36000L))
    "Australia/Darwin" | "Australia/North" => Some(fixed_tz(34200L))
    "Australia/Perth" | "Australia/West" => Some(fixed_tz(28800L))
    "Pacific/Auckland" | "NZ" => Some(nz_dst(43200L))
    "Pacific/Fiji" => Some(fixed_tz(43200L))
    "Pacific/Guam" => Some(fixed_tz(36000L))
    "Pacific/Pago_Pago" => Some(fixed_tz(-39600L))
    // Africa
    "Africa/Lagos" | "Africa/Algiers" | "Africa/Tunis" => Some(fixed_tz(3600L))
    "Africa/Johannesburg" | "Africa/Harare" => Some(fixed_tz(7200L))
    "Africa/Cairo" => Some(egypt_dst(7200L))
    "Africa/Nairobi" | "Africa/Addis_Ababa" => Some(fixed_tz(10800L))
    _ => None
  }
}

///|
/// Resolves a CEL timezone specifier (fixed offset `[+|-]HH:MM` or IANA zone name)
/// to an offset in seconds east of UTC at instant `utc_secs`.
pub fn resolve_timezone_offset(
  tz : StringView,
  utc_secs : Int64,
) -> Result[Int64, ChronoError] {
  let s = tz.trim().to_owned()
  match parse_timezone_offset(s) {
    Ok(off) => Ok(off)
    Err(_) =>
      match lookup_iana_rule(s) {
        Some(rule) => Ok(eval_dst_rule(rule, utc_secs))
        None => Err(InvalidTimezone("unsupported timezone specifier: \{s}"))
      }
  }
}
