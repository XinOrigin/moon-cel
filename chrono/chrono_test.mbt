///|
test "Timestamp RFC 3339 parsing, formatting, timezone conversion, and CEL accessors" {
  let ts = @chrono.Timestamp::parse("2026-12-07T14:30:45.125+08:00").unwrap()
  assert_eq(ts.format(), "2026-12-07T06:30:45.125Z")
  assert_eq(ts.get_full_year(), Ok(2026L))
  assert_eq(ts.get_month(), Ok(11L)) // 0-based December
  assert_eq(ts.get_date(), Ok(7L)) // 1-based
  assert_eq(ts.get_day_of_month(), Ok(6L)) // 0-based
  assert_eq(ts.get_day_of_week(), Ok(1L)) // Monday
  assert_eq(ts.get_hours(), Ok(6L))
  assert_eq(ts.get_hours(tz="+08:00"), Ok(14L))
  assert_eq(ts.get_minutes(), Ok(30L))
  assert_eq(ts.get_seconds(), Ok(45L))
  assert_eq(ts.get_milliseconds(), Ok(125L))

  // Leap year validation
  assert_true(@chrono.Timestamp::parse("2024-02-29T00:00:00Z") is Ok(_))
  assert_true(@chrono.Timestamp::parse("2000-02-29T00:00:00Z") is Ok(_))
  assert_true(@chrono.Timestamp::parse("2026-02-29T00:00:00Z") is Err(_))
  assert_true(@chrono.Timestamp::parse("2100-02-29T00:00:00Z") is Err(_))
  let jan1 = @chrono.Timestamp::parse("1970-01-01T00:00:00Z").unwrap()
  assert_eq(jan1.seconds, 0L)
  assert_eq(jan1.get_day_of_week(), Ok(4L)) // Thursday
  assert_eq(jan1.get_day_of_year(), Ok(0L))
}

///|
test "Duration parsing, formatting, arithmetic, and CEL accessors" {
  let d1 = @chrono.Duration::parse("1h30m15.5s").unwrap()
  assert_eq(d1.seconds, 5415L)
  assert_eq(d1.nanos, 500000000)
  assert_eq(d1.format(), "5415.5s")
  assert_eq(d1.get_hours(), 1L)
  assert_eq(d1.get_minutes(), 90L)
  assert_eq(d1.get_seconds(), 5415L)
  assert_eq(d1.get_milliseconds(), 5415500L)

  let d2 = @chrono.Duration::parse("-250ms").unwrap()
  assert_eq(d2.seconds, 0L)
  assert_eq(d2.nanos, -250000000)
  assert_eq(d2.format(), "-0.25s")

  let sum = d1.add(d2).unwrap()
  assert_eq(sum.format(), "5415.25s")

  let ts = @chrono.Timestamp::parse("2026-12-07T00:00:00Z").unwrap()
  let ts2 = ts.add_duration(@chrono.Duration::parse("24h").unwrap()).unwrap()
  assert_eq(ts2.format(), "2026-12-08T00:00:00Z")
  assert_eq(ts2.sub_timestamp(ts).unwrap().get_hours(), 24L)
  assert_true(@chrono.Duration::parse("") is Err(_))
  assert_true(@chrono.Duration::parse("10days") is Err(_))
}

///|
test "chrono: large nanosecond duration and strict RFC 3339 suffix validation" {
  let d = @chrono.Duration::parse("999999999999999ns").unwrap()
  assert_eq(d.seconds, 999999L)
  assert_eq(d.nanos, 999999999)
  assert_true(@chrono.Timestamp::parse("2026-12-07T00:00:00 Z") is Err(_))
  assert_true(@chrono.Timestamp::parse("2026-12-07T00:00:00UTC") is Err(_))
  assert_true(@chrono.Timestamp::parse("2026-12-07T00:00:00+08:00") is Ok(_))
}
