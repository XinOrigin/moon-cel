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
  assert_eq(d1.get_milliseconds(), 500L)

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

///|
test "chrono: 2024-2026 IANA timezone rules (Almaty, Cairo, Jerusalem)" {
  // Asia/Almaty: fixed UTC+5 since 2024-03-01 (no DST)
  let winter_alm = @chrono.Timestamp::parse("2025-01-15T00:00:00Z").unwrap()
  let summer_alm = @chrono.Timestamp::parse("2025-07-01T00:00:00Z").unwrap()
  assert_eq(winter_alm.get_hours(tz="Asia/Almaty"), Ok(5L))
  assert_eq(summer_alm.get_hours(tz="Asia/Almaty"), Ok(5L))

  // Africa/Cairo: last Friday of April 00:00 EET -> last Thursday of October 24:00 EEST
  // 2025: starts Apr 25 00:00 EET (2025-04-24T22:00:00Z), ends Oct 30 24:00 EEST (2025-10-30T21:00:00Z)
  let cairo_before_start = @chrono.Timestamp::parse("2025-04-24T21:59:59Z").unwrap()
  let cairo_at_start = @chrono.Timestamp::parse("2025-04-24T22:00:00Z").unwrap()
  assert_eq(cairo_before_start.get_hours(tz="Africa/Cairo"), Ok(23L))
  assert_eq(cairo_at_start.get_hours(tz="Africa/Cairo"), Ok(1L))
  assert_eq(cairo_at_start.get_date(tz="Africa/Cairo"), Ok(25L))

  let cairo_before_end = @chrono.Timestamp::parse("2025-10-30T20:59:59Z").unwrap()
  let cairo_at_end = @chrono.Timestamp::parse("2025-10-30T21:00:00Z").unwrap()
  assert_eq(cairo_before_end.get_hours(tz="Africa/Cairo"), Ok(23L))
  assert_eq(cairo_at_end.get_hours(tz="Africa/Cairo"), Ok(23L))
  assert_eq(cairo_at_end.get_date(tz="Africa/Cairo"), Ok(30L))

  // 2024 Oct 31 is Thursday -> DST ends 2024-10-31T21:00:00Z (not Oct 24)
  let cairo_2024_oct31 = @chrono.Timestamp::parse("2024-10-31T20:00:00Z").unwrap()
  assert_eq(cairo_2024_oct31.get_hours(tz="Africa/Cairo"), Ok(23L))

  // Asia/Jerusalem / Asia/Tel_Aviv / Israel: Fri before last Sun Mar 02:00 IST -> last Sun Oct 02:00 IDT
  // 2025: last Sun Mar is Mar 30 -> Fri before is Mar 28 02:00 IST (2025-03-28T00:00:00Z)
  let il_before_start = @chrono.Timestamp::parse("2025-03-27T23:59:59Z").unwrap()
  let il_at_start = @chrono.Timestamp::parse("2025-03-28T00:00:00Z").unwrap()
  assert_eq(il_before_start.get_hours(tz="Asia/Jerusalem"), Ok(1L))
  assert_eq(il_at_start.get_hours(tz="Asia/Jerusalem"), Ok(3L))
  assert_eq(il_at_start.get_hours(tz="Asia/Tel_Aviv"), Ok(3L))
  assert_eq(il_at_start.get_hours(tz="Israel"), Ok(3L))

  // 2025: last Sun Oct is Oct 26 02:00 IDT (2025-10-25T23:00:00Z)
  let il_before_end = @chrono.Timestamp::parse("2025-10-25T22:59:59Z").unwrap()
  let il_at_end = @chrono.Timestamp::parse("2025-10-25T23:00:00Z").unwrap()
  assert_eq(il_before_end.get_hours(tz="Asia/Jerusalem"), Ok(1L))
  assert_eq(il_at_end.get_hours(tz="Asia/Jerusalem"), Ok(1L))
  assert_eq(il_at_end.get_date(tz="Asia/Jerusalem"), Ok(26L))

  // 2028: Mar 31 is Friday, last Sun Mar is Mar 26 -> Fri before is Mar 24 (NOT Mar 31)
  let il_2028_mar24 = @chrono.Timestamp::parse("2028-03-24T00:00:00Z").unwrap()
  assert_eq(il_2028_mar24.get_hours(tz="Asia/Jerusalem"), Ok(3L))
}

///|
test "chrono: Duration::parse fractional precision beyond 9 digits for larger units" {
  let d_h = @chrono.Duration::parse("0.0000000005h").unwrap()
  assert_eq(d_h.seconds, 0L)
  assert_eq(d_h.nanos, 1800)

  let d_neg_h = @chrono.Duration::parse("-0.0000000005h").unwrap()
  assert_eq(d_neg_h.seconds, 0L)
  assert_eq(d_neg_h.nanos, -1800)

  let d_h_full = @chrono.Duration::parse("1.0000000005h").unwrap()
  assert_eq(d_h_full.seconds, 3600L)
  assert_eq(d_h_full.nanos, 1800)

  let d_h_10 = @chrono.Duration::parse("0.1234567895h").unwrap()
  assert_eq(d_h_10.seconds, 444L)
  assert_eq(d_h_10.nanos, 444442200)

  let d_m = @chrono.Duration::parse("0.0000000005m").unwrap()
  assert_eq(d_m.seconds, 0L)
  assert_eq(d_m.nanos, 30)

  let d_ms = @chrono.Duration::parse("0.1234567895ms").unwrap()
  assert_eq(d_ms.seconds, 0L)
  assert_eq(d_ms.nanos, 123456)
}

///|
test "CEL duration components require a digit before or after the dot" {
  assert_eq(@chrono.Duration::parse_cel("1.s").unwrap().format(), "1s")
  assert_eq(@chrono.Duration::parse_cel("-.5s").unwrap().format(), "-0.5s")
  assert_eq(@chrono.Duration::parse_cel("1.m2.5s").unwrap().format(), "62.5s")
  for invalid in [".s", "-.s", "1..s", "1.s.s", "."] {
    assert_true(@chrono.Duration::parse_cel(invalid) is Err(_))
  }
}
