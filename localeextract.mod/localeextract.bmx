' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict
Rem
bbdoc: Find translatable BlitzMax expressions and references to generated bindings.
about: Use #TLocaleExtractor to propose wording and #TLocaleReferenceScanner to inspect existing
calls. Both work on source text without running the application.
End Rem
Module BlitzMax.LocaleExtract

Import BlitzMax.Language
Import BRL.Map
Import BRL.LinkedList

Rem
bbdoc: A candidate expression and its suggested English template.
End Rem
Type TLocaleOccurrence
	Rem
	bbdoc: File path, one-based line and column, matching context and exact source expression.
	End Rem
	Field path:String, line:Int, column:Int, context:String, expression:String
	Rem
	bbdoc: Zero-based source range [first, finish) and a flag indicating repeated expressions. Review side effects before combining repeated evaluations.
	End Rem
	Field first:Int, finish:Int, repeats:Int
	Rem
	bbdoc: Proposed wording, placeholder names, corresponding source expressions and names inferred to be integers.
	End Rem
	Field wording:String, arguments:String[], expressions:String[], integers:String[]

	Rem
	bbdoc: Formats the source position for a diagnostic.
	returns: Path, line and column separated by colons.
	End Rem
	Method Location:String()
		Return path+":"+line+":"+column
	End Method
End Type

' Positions are zero-based argument indices. Only inspect complete arguments,
' never the strings inside a nested lookup, logger or formatting call.
Rem
bbdoc: Scans BlitzMax tokens for strings in known user interface contexts.
End Rem
Type TLocaleExtractor
	Rem
	bbdoc: Registered call names mapped to argument positions. Use Register to configure the scanner.
	End Rem
	Field calls:TMap=New TMap

	Rem
	bbdoc: Creates a scanner with common text, menu and control calls registered.
	End Rem
	Method New()
		For Local name:String=EachIn ["UILabel","UIButton","UICheckBox","UIRadioButton","UIToggle","UISwitch","UITextField", ..
			"UIGroupBox","UIHyperlink","UISplitButton","TUIWindow","SetTitle","SetText","SetMessage","SetLabel","SetTooltip", ..
			"WithTooltip","WithAccessibleName","WithPlaceholder","OpenFile","OpenFiles","SaveFile","ChooseFolder","AddTab", ..
			"AddColumn","AddMenu","RequestFile","UIBadge","UIInput","UIPasswordField","UISearchField","UIStatusBar", ..
			"UISection","UIRequired","UITab","UITableColumn","UIThreeStateCheckBox","UITreeNode","UILazyTreeNode","UIPagedTreeNode", ..
			"UIPropertyPage","UIPropertySheet","UIWizardPage","UIWizardDialog","AddAction","SetCaption","SetPlaceholder", ..
			"Print","DrawText","CreateButton","CreateMenu","CreateWindow","CreateLabel","RequestDir"]
			Register(name,[0])
		Next
		For Local name:String=EachIn ["Alert","AddMenuAction","AddSubmenu","AddDynamicSubmenu","RequestText","UIMessageDialog", ..
			"UIProgressDialog","UIConfirmDialog","UITaskDialog","UIErrorDialog","UIExceptionDialog","UICredentialDialog"]
			Register(name,[0,1])
		Next
		For Local name:String=EachIn ["SetGadgetText","SetGadgetToolTip","SetStatusText"]
			Register(name,[1])
		Next
		Register("AddGadgetItem",[1,4])
		Register("Notify",[0,2])
		Register("Confirm",[0,1,3])
		Register("Prompt",[0,1,4])
		Register("UIInputDialog",[0,1,4])
		Register("Proceed",[0])
	End Method

	Rem
	bbdoc: Adds or replaces the argument positions inspected for a call.
	param: Case-insensitive call name.
	param: Zero-based positions to scan, for example [0] for the first argument.
	End Rem
	Method Register(name:String,positions:Int[])
		Local sorted:Int[]=positions[..]
		sorted.Sort()
		calls.Insert(name.ToLower(),sorted)
	End Method

	Rem
	bbdoc: Finds potential messages in a compilation unit without changing it.
	returns: Source occurrences with proposed templates and placeholder mappings.
	param: Complete BlitzMax source text.
	param: Optional filename to include in each location.
	about: Treat the results as suggestions. Check inferred argument types and repeated expressions
	before replacing any source.
	End Rem
	Method Scan:TLocaleOccurrence[](text:String,path:String="")
		Local result:TLexResult=TBlitzMaxLexer.Lex(text,path)
		Local tokens:TSyntaxToken[]=result.tokens
		Local hits:TList=New TList
		For Local i:Int=0 Until tokens.Length-1
			If tokens[i].kind<>TOKEN_IDENTIFIER And tokens[i].kind<>TOKEN_KEYWORD Then Continue
			Local name:String=tokens[i].text.ToLower()
			Local positions:Int[]=Int[](calls.ValueForKey(name))
			Local first:Int=i+2, call:Int=tokens[i+1].text="("
			If Not call Then
				If tokens[i+1].text=":" And i+3<tokens.Length And tokens[i+2].text.ToLower()="string" And tokens[i+3].text="=" Then first=i+4
				If tokens[first-1].text="=" Then
					If Not IsAssignment(tokens,i) Then Continue
					Select name
						Case "text","title","caption","tooltip","placeholder","accessiblename","emptytext","label"
							positions=[0]
						Default
							Continue
					End Select
				Else If positions.Length And tokens[i+1].text<>"." Then
					first=i+1
				Else
					Continue
				End If
			End If
			If Not positions.Length Then Continue
			Local depth:Int=0, arg:Int=0
			For Local j:Int=first Until tokens.Length
				Local token:TSyntaxToken=tokens[j]
				If token.kind=TOKEN_NEWLINE And tokens[j-1].text=".." Then Continue
				Local finish:Int=token.kind=TOKEN_NEWLINE Or token.kind=TOKEN_EOF Or token.text=";"
				If finish And depth>0 And name="uilabel" Then
					' A mapped label commonly returns its wording from a closure.
					For Local k:Int=first Until j-2
						If tokens[k].text.ToLower()="function" And tokens[k+1].text=":" And tokens[k+2].text.ToLower()="string" Then
							LabelReturns(result,j+1,hits)
							Exit
						End If
					Next
				End If
				If finish Or (depth=0 And (token.text="," Or token.text=")")) Then
					For Local index:Int=EachIn positions
						If index=arg And Not depth And (Not call Or Not finish) Then Candidate(result,i,first,j,hits)
					Next
					If token.text<>"," Or arg>=positions[positions.Length-1] Then Exit
					arg:+1
					first=j+1
				Else If token.text="(" Or token.text="[" Then
					depth:+1
				Else If token.text=")" Or token.text="]" Then
					depth:-1
				End If
			Next
		Next
		Local output:TLocaleOccurrence[]=New TLocaleOccurrence[hits.Count()], n:Int
		For Local item:TLocaleOccurrence=EachIn hits
			output[n]=item
			n:+1
		Next
		Return output
	End Method

	Private
	' A comparison, parameter default or compile-time constant cannot be
	' safely rewritten as a runtime display assignment.
	Function IsAssignment:Int(tokens:TSyntaxToken[],index:Int)
		For Local i:Int=index-1 To 0 Step -1
			If tokens[i].kind=TOKEN_NEWLINE Then Exit
			Select tokens[i].text.ToLower()
				Case ";","then","else"
					Exit
				Case "if","elseif","while","until","case","return","assert","const","method","function","=","("
					Return False
			End Select
		Next
		Return True
	End Function

	Function LabelReturns(result:TLexResult,first:Int,hits:TList)
		Local tokens:TSyntaxToken[]=result.tokens
		For Local i:Int=first Until tokens.Length-1
			Select tokens[i].text.ToLower()
				Case "endfunction","function"
					Return
				Case "end"
					If tokens[i+1].text.ToLower()="function" Then Return
				Case "return"
					Local finish:Int=i+1
					While finish<tokens.Length And tokens[finish].kind<>TOKEN_NEWLINE And tokens[finish].kind<>TOKEN_EOF And tokens[finish].text<>";"
						finish:+1
					Wend
					Candidate(result,i,i+1,finish,hits)
			End Select
		Next
	End Function

	Function Candidate(result:TLexResult,owner:Int,first:Int,finish:Int,hits:TList)
		Local tokens:TSyntaxToken[]=result.tokens
		Local hit:TLocaleOccurrence=New TLocaleOccurrence
		Local depth:Int, start:Int=first, literal:String
		For Local j:Int=first To finish
			If j<finish Then
				Local symbol:String=tokens[j].text
				If symbol="(" Or symbol="[" Then depth:+1
				If symbol=")" Or symbol="]" Then depth:-1
				If depth Or symbol<>"+" Then Continue
			End If
			While start<j And (tokens[start].text=".." Or tokens[start].kind=TOKEN_NEWLINE)
				start:+1
			Wend
			Local stop:Int=j
			While stop>start And (tokens[stop-1].text=".." Or tokens[stop-1].kind=TOKEN_NEWLINE)
				stop:-1
			Wend
			If stop<=start Then Return
			Local token:TSyntaxToken=tokens[start]
			If token.kind=TOKEN_STRING_LITERAL Or token.kind=TOKEN_MULTILINE_STRING_LITERAL Then
				If stop<>start+1 Or Not token.text.EndsWith("~q") Or token.text.Length<2 Then Return
				Local value:String=TConstantEvaluator.DecodeString(token.text,token.kind=TOKEN_MULTILINE_STRING_LITERAL)
				If value.Contains(Chr(0)) Then Return
				literal:+value
				hit.wording:+value.Replace("{","{{").Replace("}","}}")
			Else
				' Preserve expressions as suggestions only. Never run source code.
				Local base:String="value"
				For Local k:Int=start Until stop
					If tokens[k].kind=TOKEN_STRING_LITERAL Or tokens[k].kind=TOKEN_MULTILINE_STRING_LITERAL Then Return
					If tokens[k].kind=TOKEN_IDENTIFIER Then base=tokens[k].text
				Next
				Local expression:String=result.source.text[token.span.start..tokens[stop-1].span.start+tokens[stop-1].span.length]
				Local key:String=base, suffix:Int=2, existing:Int=False
				For Local k:Int=0 Until hit.arguments.Length
					If hit.expressions[k]=expression Then key=hit.arguments[k]; existing=True; hit.repeats=True; Exit
					If hit.arguments[k].ToLower()=key.ToLower() Then key=base+suffix; suffix:+1
				Next
				If Not existing Then
					hit.arguments:+[key]
					hit.expressions:+[expression]
					If token.text.ToLower()="int" Or token.text.ToLower()="long" Or token.kind=TOKEN_INTEGER_LITERAL Then hit.integers:+[key]
				End If
				hit.wording:+"{"+key+"}"
			End If
			start=j+1
		Next
		If Not literal.Trim() Then Return
		While first<finish And (tokens[first].text=".." Or tokens[first].kind=TOKEN_NEWLINE)
			first:+1
		Wend
		hit.first=tokens[first].span.start
		hit.finish=tokens[finish-1].span.start+tokens[finish-1].span.length
		Local position:TSourcePosition=result.source.Position(hit.first)
		hit.path=result.source.path
		hit.line=position.line+1
		hit.column=position.column+1
		hit.context=tokens[owner].text
		hit.expression=result.source.text[hit.first..hit.finish]
		hits.AddLast(hit)
	End Function
End Type

' Analyse the original file, before applying any replacements. Keep imports
' outside conditional compilation and ignore commented-out import lines.
Rem
bbdoc: Import placement information for a BlitzMax source file.
End Rem
Type TLocaleSourceHeader
	Rem
	bbdoc: Zero-based insertion offset, decoded quoted import paths and detected line ending.
	End Rem
	Field offset:Int, imports:String[], newline:String="~n"

	Rem
	bbdoc: Examines the file header to find a position for additional imports.
	param: Original source including its line endings.
	End Rem
	Method New(text:String)
		If text.Contains("~r~n") Then newline="~r~n" Else If text.Contains("~r") Then newline="~r"
		Local tokens:TSyntaxToken[]=TBlitzMaxLexer.Lex(text).tokens
		Local header:Int=True
		For Local i:Int=0 Until tokens.Length-1
			Local token:TSyntaxToken=tokens[i]
			If token.kind=TOKEN_NEWLINE Or token.kind=TOKEN_PRAGMA Then Continue
			Local name:String=token.text.ToLower()
			If name="import" And tokens[i+1].kind=TOKEN_STRING_LITERAL Then
				imports:+[TConstantEvaluator.DecodeString(tokens[i+1].text,False)]
			End If
			If Not header Then Continue
			Select name
				Case "superstrict","strict","framework","module","moduleinfo","import","nodebug"
					While i+1<tokens.Length And tokens[i].kind<>TOKEN_NEWLINE
						i:+1
					Wend
					offset=tokens[i].span.start+tokens[i].span.length
				Default
					header=False
			End Select
		Next
	End Method
End Type

Include "references.inc.bmx"
