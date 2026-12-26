# BlitzMax.LocaleRelativeTime

Display a signed offset relative to a reference time. Choose the unit and
calculate the offset in your application. Negative values describe the past
and positive values describe the future.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleRelativeTime

Local ctx:TLocaleContext = New TLocaleContext("en-US")
Print ctx.FormatRelativeTime(-1, "day")       ' yesterday
Print ctx.FormatRelativeTime(-1, "day", True) ' 1 day ago
Print ctx.FormatRelativeTime(-3, "minute")    ' 3 minutes ago
Print ctx.FormatRelativeTime(2, "week")       ' in 2 weeks
```

Supported units are second, minute, hour, day, week, month, quarter and
year. The default uses special words where available. Pass `True` to
always show a number. For calendar days, calculate the difference between
local dates so that crossing midnight can change the wording.

In a [catalogue](../locale.mod/CATALOGUES.md), declare an integer
placeholder and write `{offset:relative:day}` or
`{offset:relative:day:numeric}`. This renderer can be used independently
of LocaleNumbers and LocaleDates.
