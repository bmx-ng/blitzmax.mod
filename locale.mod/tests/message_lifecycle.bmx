SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleSource
Import BRL.TextStream

Function Check(ok:Int, reason:String)
	If Not ok Then Throw reason
End Function

If AppArgs.Length<>3 Then Throw "Pass the fixtures directory and a fresh output directory."
Local en:String = AppArgs[1]+"/toolchain_language_en.bmxloc.toml"
Local target:TMessageFile = TMessageFile.Load(AppArgs[1]+"/toolchain_language_de.bmxloc.toml")
Local original:TMessageFile = TMessageFile.Load(en)
Local prefix:String = AppArgs[2]+"/lifecycle"
If FileType(prefix+".toml") Or FileType(prefix+".bmxcat") Or FileType(prefix+".sync") Then Throw "Choose fresh output paths."
For Local state:String = EachIn ["archived","removed","invalid"]
	Local text:String = LoadText(en).Replace("[[message]]","[[message]]~nlifecycle = "+TomlQuote(state))
	Check(SaveText(text,prefix+".toml",ETextStreamFormat.UTF8,False),"write fixture")
	Local source:TMessageFile
	Try
		source = TMessageFile.Load(prefix+".toml")
	Catch issue:Object
		If state<>"invalid" Then Throw issue
	End Try
	If state="invalid" Then
		Check(Not source,"reject unsupported lifecycle")
		Continue
	End If
	Check(RegistryLockText(source)=RegistryLockText(original),"stable permanent registry")
	Check(SyncTranslation(source,"de",target,prefix+".sync")=0,"lifecycle is independent of wording")
	Local synced:TMessageFile = TMessageFile.Load(prefix+".sync")
	Check(synced.messages[0].translated And synced.messages[0].text=target.messages[0].text,"preserve translation")
	CompileCatalogue(source,synced,prefix+".bmxcat")
	Local expected:Int = state="archived"
	Check(TLocaleCatalogue.Load(prefix+".bmxcat").Contains(1)=expected,"compiled entry "+state)
	Local code:String = GenerateLocaleBindings(source)
	Check(code.Contains("LANGUAGE_MSG_TEST_CATALOGUE_PRECEDENCE")=expected And code.Contains("Function TestCataloguePrecedence")=expected,"generated API "+state)
Next
Print "Locale lifecycle checks passed"
