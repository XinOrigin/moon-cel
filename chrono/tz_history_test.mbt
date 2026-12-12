///|
fn assert_iana_offset(
  utc : String,
  zone : String,
  expected : Int64,
) -> Unit raise {
  let ts = @chrono.Timestamp::parse(utc).unwrap()
  assert_eq(@chrono.resolve_timezone_offset(zone, ts.seconds), Ok(expected))
}

///|
test "tzdb: New York applies the rule in effect at each transition" {
  assert_iana_offset("2006-03-20T12:00:00Z", "America/New_York", -18000L)
  assert_iana_offset("2006-04-02T06:59:59Z", "America/New_York", -18000L)
  assert_iana_offset("2006-04-02T07:00:00Z", "America/New_York", -14400L)
  assert_iana_offset("2006-04-02T07:00:01Z", "America/New_York", -14400L)
  assert_iana_offset("2007-03-11T06:59:59Z", "America/New_York", -18000L)
  assert_iana_offset("2007-03-11T07:00:00Z", "America/New_York", -14400L)
  assert_iana_offset("2006-03-20T12:00:00Z", "US/Eastern", -18000L)
  assert_iana_offset("1800-07-01T12:00:00Z", "America/New_York", -17762L)
  assert_iana_offset("2100-01-01T12:00:00Z", "America/New_York", -18000L)
  assert_iana_offset("2100-07-01T12:00:00Z", "America/New_York", -14400L)
}

///|
test "tzdb: historical DST and standard-offset changes are distinct" {
  assert_iana_offset("1991-07-01T12:00:00Z", "Asia/Shanghai", 32400L)
  assert_iana_offset("1992-07-01T12:00:00Z", "Asia/Shanghai", 28800L)
  assert_iana_offset("1991-07-01T12:00:00Z", "PRC", 32400L)
  assert_iana_offset("2024-02-29T17:59:59Z", "Asia/Almaty", 21600L)
  assert_iana_offset("2024-02-29T18:00:00Z", "Asia/Almaty", 18000L)
}

///|
test "tzdb: second-granularity offset changes the local year and date" {
  let ts = @chrono.Timestamp::parse("1970-01-01T00:44:00.125Z").unwrap()
  let tz = "Africa/Monrovia"
  assert_eq(@chrono.resolve_timezone_offset(tz, ts.seconds), Ok(-2670L))
  assert_eq(ts.get_full_year(tz~), Ok(1969L))
  assert_eq(ts.get_month(tz~), Ok(11L))
  assert_eq(ts.get_date(tz~), Ok(31L))
  assert_eq(ts.get_day_of_month(tz~), Ok(30L))
  assert_eq(ts.get_day_of_year(tz~), Ok(364L))
  assert_eq(ts.get_day_of_week(tz~), Ok(3L))
  assert_eq(ts.get_hours(tz~), Ok(23L))
  assert_eq(ts.get_minutes(tz~), Ok(59L))
  assert_eq(ts.get_seconds(tz~), Ok(30L))
  assert_eq(ts.get_milliseconds(tz~), Ok(125L))
}

///|
test "tzdb: date-line skip and half-hour DST" {
  let before = @chrono.Timestamp::parse("2011-12-30T09:59:59Z").unwrap()
  let after = @chrono.Timestamp::parse("2011-12-30T10:00:00Z").unwrap()
  assert_eq(before.get_date(tz="Pacific/Apia"), Ok(29L))
  assert_eq(after.get_date(tz="Pacific/Apia"), Ok(31L))
  assert_iana_offset("2025-10-04T15:29:59Z", "Australia/Lord_Howe", 37800L)
  assert_iana_offset("2025-10-04T15:30:00Z", "Australia/Lord_Howe", 39600L)
}

///|
test "tzdb: fixed forms and unknown zones cannot silently change meaning" {
  assert_iana_offset("2006-03-20T12:00:00Z", "UTC", 0L)
  assert_iana_offset("2006-03-20T12:00:00Z", "02:00", 7200L)
  assert_iana_offset("2006-03-20T12:00:00Z", "-00:30", -1800L)
  assert_iana_offset("2006-03-20T12:00:00Z", "Etc/GMT+5", -18000L)
  assert_true(@chrono.resolve_timezone_offset("Not/A_Zone", 0L) is Err(_))
}
