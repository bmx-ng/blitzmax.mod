# BlitzMax.LocaleDates

Format Gregorian dates and times with regional ordering, names and clock
conventions. Supply an `SDateTime` in the desired time zone. Formatting
does not convert between time zones.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleDates

Local us:TLocaleContext = New TLocaleContext("en-US")
Local stamp:SDateTime = New SDateTime(2026, 3, 5, 15, 4, 9)
Print us.FormatDate(stamp, "short")     ' 3/5/26
Print us.FormatTime(stamp, "short", 24) ' 15:04
Print us.FormatDateTime(stamp, "full")  ' Thursday, March 5, 2026 at 3:04:09 PM
```

Dates and combined displays accept `short`, `medium`, `long` or `full`.
Time alone accepts `short` or `medium`. All three methods default to
`medium`. Omit the clock argument for the regional convention or pass
12 or 24 to override it.

In a [catalogue](../locale.mod/CATALOGUES.md), declare `stamp` as
`datetime`. A translator can use `{stamp:date:full}` and
`{stamp:time:short:24}` separately to place them in a sentence.
