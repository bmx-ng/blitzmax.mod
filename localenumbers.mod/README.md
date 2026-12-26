# BlitzMax.LocaleNumbers

Import this module to format numbers, currencies and percentages using the
language and region of a [locale context](../locale.mod/README.md). Use a
decimal point and no grouping in the input, even when the output uses a comma.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleNumbers
Import Math.Decimal

Local de:TLocaleContext = New TLocaleContext("de-DE")
Local amount:TDecimal = New TDecimal("1234.50")
Print de.FormatCurrency(amount, "EUR")     ' 1.234,50 €
Print de.FormatNumber("1234.5", 2, False) ' 1234,50
Print de.FormatPercent("0.125", 1)        ' 12,5 %
```

The precision is the number of fractional digits. Leave it at -1 for
automatic precision or the currency's default. Grouping is on by default.
Pass `False` after the precision to suppress it for one value. Percentages
take a ratio, so `1` means 100%. Currency formatting does no conversion.

Use `TDecimal` or decimal text to avoid rounding through binary floating
point. In a catalogue, declare a decimal placeholder and use a format such
as `{price:currency:EUR}`, `{ratio:percent:1}` or `{value:number:2:nogroup}`.
