SuperStrict
Import BlitzMax.LocaleSource
Import BlitzMax.LocaleNumbers
Import Math.Decimal
If Not TLocaleNumberFormat.Available() Or TLocaleDateFormat.Available() Then Throw "Expected only number formatting"
Function Check(actual:String,expected:String)
	If actual<>expected Then Throw "Expected ["+expected+"] got ["+actual+"]"
End Function
Local us:TLocaleContext=New TLocaleContext("en-US")
Local de:TLocaleContext=New TLocaleContext("de-DE")
Check(us.FormatNumber("999.995",2),"1,000.00")
Check(de.FormatCurrency("1234.5","EUR"),"1.234,50 €")
Check(us.FormatPercent("0.125",1),"12.5%")
Local price:TDecimal=New TDecimal("12345678901234567890.125")
Check(us.FormatTemplate("{price:currency:USD}",[TMessageArg.CreateDecimal("price",price)]),"$12,345,678,901,234,567,890.13")
Print "Number checks passed"
Check(us.FormatNumber("-1.005",2),"-1.01")
Check(us.FormatNumber("1.23E-3",6),"0.001230")
Check(us.FormatNumber("0.999",0),"1")
Check(us.FormatNumber("9223372036854775807"),"9,223,372,036,854,775,807")
Check(us.FormatNumber(12345,2,False),"12345.00")
Check(us.FormatCurrency("1234.50","JPY"),"¥1,235")
Check(us.FormatCurrency("1234.5","KWD"),"KWD 1,234.500")
Check(us.FormatPercent("1.2500",0),"125%")
Check(de.FormatPercent("0.12345",2),"12,35 %")
Check(de.FormatTemplate("{n} / {n:number} / {n:number:2:nogroup}",[TMessageArg.CreateInt("n",12345)]),"12345 / 12.345 / 12345,00")
Check(de.FormatTemplate("{n:percent:1}",[TMessageArg.CreateDecimal("n","0.125")]),"12,5 %")
de.locale="fr-FR"
Check(de.FormatNumber("1234.50"),"1 234,50")
de.locale="en-IN"
Check(de.FormatNumber("12345678"),"1,23,45,678")
de.locale="de_CH"
Check(de.FormatNumber("12345.67"),"12’345.67")
de.locale="es-ES"
Check(de.FormatNumber("1234.5"),"1234,5")
de.locale="ar-EG"
Check(de.FormatNumber("1234.50"),"١٬٢٣٤٫٥٠")
de.locale="unknown"
Check(de.FormatNumber("1234.50"),"1,234.50")
For Local spec:String=EachIn ["number:-1","number:101","currency","currency:123","number:4:wrong","percent:2:group:group","unknown"]
	Local rejected:Int
	Try
		TLocaleNumberFormat.Parse(spec)
	Catch problem:String
		rejected=True
	End Try
	If Not rejected Then Throw "Accepted "+spec
Next
Print "Regional and validation checks passed"
Check(us.FormatNumber(price,2,False),"12345678901234567890.13")
Check(us.FormatCurrency(price,"USD"),"$12,345,678,901,234,567,890.13")
Check(us.FormatPercent(New TDecimal("0.123456"),2),"12.35%")
Check(us.FormatNumber(Double(1234.5),1),"1,234.5")
Print "Direct decimal checks passed"
de.locale="de-AT"
Check(de.FormatCurrency("12345.67","EUR"),"€ 12.345,67")
de.locale="en-CH"
Check(de.FormatCurrency("12345.67","EUR"),"€12,345.67")
de.locale="nl-NL"
Check(de.FormatCurrency("-12345.67","EUR"),"€ -12.345,67")
Local msg:TSourceMessage=New TSourceMessage
Local param:TSourcePlaceholder=New TSourcePlaceholder
param.name="price"
param.kind="string"
msg.placeholders=[param]
msg.text="{price:currency:USD}"
Local failed:Int
Try
	ValidateTemplate(msg,"test")
Catch invalid:String
	failed=True
End Try
If Not failed Then Throw "Numeric formatting accepted a string argument"
param.kind="decimal"
ValidateTemplate(msg,"test")
Check(us.FormatTemplate("{{price:number}} {price:number:2}",[TMessageArg.CreateDecimal("price","1.235")]),"{price:number} 1.24")
Print "Monetary pattern and template checks passed"
