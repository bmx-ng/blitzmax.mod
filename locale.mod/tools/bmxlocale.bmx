' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Framework BRL.StandardIO
Import BlitzMax.LocaleSource

Function IsCataloguePathComponent:Int(value:String)
	If Not value.length Then Return False
	For Local index:Int = 0 Until value.length
		Local code:Int = value[index]
		If (code >= 48 And code <= 57) Or (code >= 97 And code <= 122) Or code = 45 Or code = 95 Then Continue
		Return False
	Next
	Return True
End Function

Function InstallCatalogue:String(cataloguePath:String, sdkPath:String)
	If Not cataloguePath.ToLower().EndsWith(".bmxcat") Then Throw "Compiled catalogue input must use the .bmxcat extension: " + cataloguePath
	If FileType(sdkPath) <> FILETYPE_DIR Then Throw "SDK path is not a directory: " + sdkPath
	Local catalogue:TLocaleCatalogue = TLocaleCatalogue.Load(cataloguePath)
	Local domain:String = catalogue.domain.ToLower()
	Local locale:String = TLocaleContext.NormalizeLocale(catalogue.locale)
	If Not IsCataloguePathComponent(domain) Then Throw "Compiled catalogue has an invalid domain: " + catalogue.domain
	If Not IsCataloguePathComponent(locale) Or locale = "en" Then Throw "Compiled catalogue has an invalid install locale: " + catalogue.locale
	Local destinationDirectory:String = sdkPath + "/bin/locales/" + locale
	If Not CreateDir(destinationDirectory, True) Or FileType(destinationDirectory) <> FILETYPE_DIR Then
		Throw "Unable to create locale catalogue directory: " + destinationDirectory
	End If
	Local destination:String = destinationDirectory + "/" + domain + ".bmxcat"
	If Not CopyFile(cataloguePath, destination) Then Throw "Unable to install locale catalogue: " + destination
	Return destination
End Function

Function VerifyCatalogue:TLocaleCatalogue(cataloguePath:String)
	If Not cataloguePath.ToLower().EndsWith(".bmxcat") Then Throw "Compiled catalogue input must use the .bmxcat extension: " + cataloguePath
	Local catalogue:TLocaleCatalogue = TLocaleCatalogue.Load(cataloguePath)
	If Not IsCataloguePathComponent(catalogue.domain.ToLower()) Then Throw "Compiled catalogue has an invalid domain: " + catalogue.domain
	Local locale:String = TLocaleContext.NormalizeLocale(catalogue.locale)
	If Not IsCataloguePathComponent(locale) Or locale = "en" Then Throw "Compiled catalogue has an invalid locale: " + catalogue.locale
	Return catalogue
End Function

Type TExtractionCandidate
	Field source:String
	Field line:Int
	Field callName:String
	Field code:String
	Field messageExpression:String
End Type

Function SortCandidates(values:TExtractionCandidate[])
	For Local index:Int = 1 Until values.length
		Local value:TExtractionCandidate = values[index]
		Local target:Int = index
		While target > 0 And (values[target - 1].line > value.line Or (values[target - 1].line = value.line And values[target - 1].callName > value.callName))
			values[target] = values[target - 1]
			target :- 1
		Wend
		values[target] = value
	Next
End Function

Function SortStrings(values:String[])
	For Local index:Int = 1 Until values.length
		Local value:String = values[index]
		Local target:Int = index
		While target > 0 And values[target - 1] > value
			values[target] = values[target - 1]
			target :- 1
		Wend
		values[target] = value
	Next
End Function

Function CollectSourceFiles:String[](path:String)
	Local result:String[] = New String[0]
	Select FileType(path)
		Case FILETYPE_FILE
			If path.ToLower().EndsWith(".bmx") Then result :+ [path]
		Case FILETYPE_DIR
			Local names:String[] = LoadDir(path)
			SortStrings(names)
			For Local name:String = EachIn names
				If name = "." Or name = ".." Or name = ".git" Or name = ".bmx" Then Continue
				result :+ CollectSourceFiles(path + "/" + name)
			Next
		Default
			Throw "Source path does not exist: " + path
	End Select
	Return result
End Function

Function SourceLine:Int(source:String, offset:Int)
	Local line:Int = 1
	For Local index:Int = 0 Until Min(offset, source.length)
		If source[index] = 10 Then line :+ 1
	Next
	Return line
End Function

Function ClosingParenthesis:Int(source:String, opening:Int)
	Local depth:Int = 1
	Local quoted:Int
	For Local index:Int = opening + 1 Until source.length
		Local code:Int = source[index]
		If quoted Then
			If code = 126 Then
				index :+ 1
			Else If code = 34 Then
				quoted = False
			End If
		Else
			Select code
				Case 34
					quoted = True
				Case 40
					depth :+ 1
				Case 41
					depth :- 1
					If depth = 0 Then Return index
			End Select
		End If
	Next
	Return -1
End Function

Function SplitCallArguments:String[](source:String, startOffset:Int, endOffset:Int)
	Local result:String[] = New String[0]
	Local argumentStart:Int = startOffset
	Local depth:Int
	Local quoted:Int
	For Local index:Int = startOffset Until endOffset
		Local code:Int = source[index]
		If quoted Then
			If code = 126 Then
				index :+ 1
			Else If code = 34 Then
				quoted = False
			End If
		Else
			Select code
				Case 34
					quoted = True
				Case 40, 91, 123
					depth :+ 1
				Case 41, 93, 125
					depth :- 1
				Case 44
					If depth = 0 Then
						result :+ [source[argumentStart..index].Trim()]
						argumentStart = index + 1
					End If
			End Select
		End If
	Next
	result :+ [source[argumentStart..endOffset].Trim()]
	Return result
End Function

Function LiteralValue:String(expression:String)
	expression = expression.Trim()
	If expression.length < 2 Or expression[0] <> 34 Then Return ""
	Local result:String
	For Local index:Int = 1 Until expression.length
		Local code:Int = expression[index]
		If code = 34 Then Return result
		If code = 126 And index + 1 < expression.length Then
			index :+ 1
			Select expression[index]
				Case 113 result :+ Chr(34)
				Case 110 result :+ "~n"
				Case 114 result :+ "~r"
				Case 116 result :+ "~t"
				Default result :+ Chr(expression[index])
			End Select
		Else
			result :+ Chr(code)
		End If
	Next
	Return ""
End Function

Function RelativeSource:String(root:String, path:String)
	Local normalizedRoot:String = root.Replace("\", "/")
	Local normalizedPath:String = path.Replace("\", "/")
	If FileType(root) = FILETYPE_DIR And normalizedPath.StartsWith(normalizedRoot + "/") Then Return normalizedPath[normalizedRoot.length + 1..]
	Return normalizedPath
End Function

Function ExtractFromFile:TExtractionCandidate[](root:String, path:String)
	Local result:TExtractionCandidate[] = New TExtractionCandidate[0]
	Local source:String = LoadText(path)
	Local callNames:String[] = ["AddDiagnostic", "AddUnsupported", "TDiagnostic.Create", "TCompilerDiagnostic.Create", "CmdError"]
	For Local callName:String = EachIn callNames
		Local marker:String = callName + "("
		Local offset:Int
		While offset < source.length
			Local found:Int = source.Find(marker, offset)
			If found < 0 Then Exit
			Local opening:Int = found + callName.length
			Local closing:Int = ClosingParenthesis(source, opening)
			If closing < 0 Then Exit
			Local arguments:String[] = SplitCallArguments(source, opening + 1, closing)
			Local code:String
			Local messageExpression:String
			If callName = "CmdError" Then
				If arguments.length Then messageExpression = arguments[0]
			Else If arguments.length >= 2 Then
				code = LiteralValue(arguments[0])
				messageExpression = arguments[1]
			End If
			' A hard-coded message begins with a literal. Quotes appearing later in
			' a generated localisation wrapper are placeholder arguments, not the
			' diagnostic text itself.
			If messageExpression.Trim().StartsWith("~q") Then
				Local candidate:TExtractionCandidate = New TExtractionCandidate
				candidate.source = RelativeSource(root, path)
				candidate.line = SourceLine(source, found)
				candidate.callName = callName
				candidate.code = code
				candidate.messageExpression = messageExpression
				result :+ [candidate]
			End If
			offset = closing + 1
		Wend
	Next
	Local lines:String[] = source.Replace("~r", "").Split("~n")
	Local statementNames:String[] = ["CmdError", "Throw"]
	For Local lineIndex:Int = 0 Until lines.length
		For Local statementName:String = EachIn statementNames
			Local marker:String = statementName + " "
			Local found:Int = lines[lineIndex].Find(marker)
			If found < 0 Then Continue
			' Ignore marker words inside quoted diagnostic text or comments.
			Local firstQuote:Int = lines[lineIndex].Find("~q")
			If firstQuote >= 0 And firstQuote < found Then Continue
			Local firstComment:Int = lines[lineIndex].Find("'")
			If firstComment >= 0 And firstComment < found Then Continue
			Local expression:String = lines[lineIndex][found + marker.length..].Trim()
			If statementName = "CmdError" Then
				Local arguments:String[] = SplitCallArguments(expression, 0, expression.length)
				If arguments.length Then expression = arguments[0]
			End If
			If expression.Find("~q") < 0 Then Continue
			Local candidate:TExtractionCandidate = New TExtractionCandidate
			candidate.source = RelativeSource(root, path)
			candidate.line = lineIndex + 1
			candidate.callName = statementName
			candidate.messageExpression = expression
			result :+ [candidate]
		Next
	Next
	SortCandidates(result)
	Return result
End Function

Function WriteExtractionReport(domain:String, sourceRoot:String, outputPath:String)
	Local candidates:TExtractionCandidate[] = New TExtractionCandidate[0]
	For Local path:String = EachIn CollectSourceFiles(sourceRoot)
		candidates :+ ExtractFromFile(sourceRoot, path)
	Next
	Local output:String = "format = 1~n"
	output :+ "domain = " + TomlQuote(domain) + "~n"
	output :+ "source_root = " + TomlQuote(sourceRoot.Replace("\", "/")) + "~n"
	output :+ "candidate_count = " + candidates.length + "~n"
	For Local candidate:TExtractionCandidate = EachIn candidates
		output :+ "~n[[candidate]]~n"
		output :+ "source = " + TomlQuote(candidate.source) + "~n"
		output :+ "line = " + candidate.line + "~n"
		output :+ "call = " + TomlQuote(candidate.callName) + "~n"
		If candidate.code.length Then output :+ "diagnostic_code = " + TomlQuote(candidate.code) + "~n"
		output :+ "message_expression = " + TomlQuote(candidate.messageExpression) + "~n"
	Next
	If Not SaveText(output, outputPath) Then Throw "Unable to write extraction report: " + outputPath
End Function

Function Usage()
	Print "bmxlocale check <english.toml> [translation.toml]"
	Print "bmxlocale generate <english.toml> <output.bmx>"
	Print "bmxlocale compile <english.toml> <translation.toml> <output.bmxcat>"
	Print "bmxlocale verify <catalogue.bmxcat>"
	Print "bmxlocale install <sdk-path> <catalogue.bmxcat> [catalogue.bmxcat ...]"
	Print "bmxlocale init <english.toml> <locale> <output.toml>"
	Print "bmxlocale sync <english.toml> <translation.toml> <output.toml>"
	Print "bmxlocale lock <english.toml> <output.lock.toml>"
	Print "bmxlocale verify-lock <english.toml> <lock.toml>"
	Print "bmxlocale extract <domain> <source-path> <output.toml>"
End Function

Try
	' BlitzMax applications start in AppDir. Command-line paths conventionally
	' belong to the directory from which the tool was launched.
	If Not ChangeDir(LaunchDir) Then Throw "Unable to use launch directory: " + LaunchDir
	If AppArgs.length < 2 Then Usage(); End
	Select AppArgs[1].ToLower()
		Case "check"
			If AppArgs.length <> 3 And AppArgs.length <> 4 Then Usage(); End
			Local source:TMessageFile = TMessageFile.Load(AppArgs[2])
			If source.locale <> "en" Then Throw "The canonical registry must use the 'en' locale"
			If AppArgs.length = 4 Then
				Local translation:TMessageFile = TMessageFile.Load(AppArgs[3])
				ValidateTranslation(source, translation)
			End If
			Print "Valid " + AppArgs[AppArgs.length - 1]
		Case "generate"
			If AppArgs.length <> 4 Then Usage(); End
			Local source:TMessageFile = TMessageFile.Load(AppArgs[2])
			If Not SaveText(GenerateLocaleBindings(source),AppArgs[3],ETextStreamFormat.UTF8,False) Then Throw "Unable to write generated source: "+AppArgs[3]
			Print "Generated " + AppArgs[3]
		Case "compile"
			If AppArgs.length <> 5 Then Usage(); End
			If Not AppArgs[4].ToLower().EndsWith(".bmxcat") Then Throw "Compiled catalogue output must use the .bmxcat extension"
			Local source:TMessageFile = TMessageFile.Load(AppArgs[2])
			Local translation:TMessageFile = TMessageFile.Load(AppArgs[3])
			CompileCatalogue(source, translation, AppArgs[4])
			Print "Compiled " + AppArgs[4]
		Case "verify"
			If AppArgs.length <> 3 Then Usage(); End
			Local catalogue:TLocaleCatalogue = VerifyCatalogue(AppArgs[2])
			Print "Verified " + AppArgs[2] + " (" + catalogue.domain + "/" + catalogue.locale + ")"
		Case "install"
			If AppArgs.length < 4 Then Usage(); End
			For Local index:Int = 3 Until AppArgs.length
				Print "Installed " + InstallCatalogue(AppArgs[index], AppArgs[2])
			Next
		Case "init"
			If AppArgs.length <> 5 Then Usage(); End
			Local source:TMessageFile = TMessageFile.Load(AppArgs[2])
			SyncTranslation(source, AppArgs[3], Null, AppArgs[4])
			Print "Initialised " + AppArgs[4]
		Case "sync"
			If AppArgs.length <> 5 Then Usage(); End
			Local source:TMessageFile = TMessageFile.Load(AppArgs[2])
			Local translation:TMessageFile = TMessageFile.Load(AppArgs[3])
			Local changed:Int = SyncTranslation(source, translation.locale, translation, AppArgs[4])
			If changed Then Print "Newly marked for review: " + changed
			Print "Synchronised " + AppArgs[4]
		Case "lock"
			If AppArgs.length <> 4 Then Usage(); End
			Local source:TMessageFile = TMessageFile.Load(AppArgs[2])
			WriteRegistryLock(source, AppArgs[3])
			Print "Locked " + AppArgs[3]
		Case "verify-lock"
			If AppArgs.length <> 4 Then Usage(); End
			Local source:TMessageFile = TMessageFile.Load(AppArgs[2])
			Local lock:TRegistryLock = TRegistryLock.Load(AppArgs[3])
			VerifyRegistryLock(source, lock)
			Print "Verified " + AppArgs[3]
		Case "extract"
			If AppArgs.length <> 5 Then Usage(); End
			WriteExtractionReport(AppArgs[2], AppArgs[3], AppArgs[4])
			Print "Extracted candidates to " + AppArgs[4]
		Default
			Usage()
			End
	End Select
Catch error:Object
	ErrPrint "bmxlocale: " + error.ToString()
	Exit_ 1
End Try
