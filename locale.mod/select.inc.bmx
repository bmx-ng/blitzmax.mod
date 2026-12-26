' Named choices stay in the template, including in individual plural forms.
' Offsets are exclusive at the end, as in ordinary BlitzMax slices.
Rem
bbdoc: A named choice within a template, with offsets into the original string.
about: A template such as `{tone:select}{:formal}Welcome{:other}Hi{:end}` chooses wording from a
string argument.
End Rem
Type TLocaleSelect
	Rem
	bbdoc: Selector name and zero-based start and exclusive end of the complete expression.
	End Rem
	Field name:String, first:Int, last:Int
	Rem
	bbdoc: Branch keys and matching start and exclusive end offsets. Slice the original template to obtain a branch body.
	End Rem
	Field keys:String[], starts:Int[], stops:Int[]
	Rem
	bbdoc: Index of the required other branch.
	End Rem
	Field fallback:Int=-1

	Rem
	bbdoc: Tests the spelling of a branch key.
	returns: True for ASCII letters or underscore followed by letters, digits, underscores or hyphens.
	param: Key without the branch marker.
	End Rem
	Function ValidKey:Int(key:String)
		If Not key Then Return False
		For Local i:Int=0 Until key.Length
			Local c:Int=key[i]
			If c=95 Or (c>=65 And c<=90) Or (c>=97 And c<=122) Then Continue
			If i And (c=45 Or (c>=48 And c<=57)) Then Continue
			Return False
		Next
		Return True
	End Function

	Rem
	bbdoc: Parses select expressions, including nested choices.
	returns: Expressions in opening order, or an empty array if none occur.
	param: Template text to inspect.
	about: Throws for malformed branches, duplicate keys, missing other branches or nesting deeper than
	16 levels.
	End Rem
	Function Scan:TLocaleSelect[](value:String)
		Local result:TLocaleSelect[]
		If Not value.Contains(":select}") And Not value.Contains("{:") Then Return result
		Local stack:TLocaleSelect[]=New TLocaleSelect[16]
		Local depth:Int, i:Int
		While i<value.Length
			If value[i]<>123 Then i:+1; Continue
			If i+1<value.Length And value[i+1]=123 Then i:+2; Continue
			Local stop:Int=value.Find("}",i+1)
			If stop<0 Then Exit
			Local token:String=value[i+1..stop]
			If token.StartsWith(":") Then
				If Not depth Then Throw "Unexpected select marker {"+token+"}"
				Local block:TLocaleSelect=stack[depth-1]
				Local key:String=token[1..]
				Local n:Int=block.keys.Length
				If n Then block.stops[n-1]=i
				If key="end" Then
					If block.fallback<0 Then Throw "Missing {:other} for "+block.name
					block.last=stop+1
					depth:-1
				Else
					If Not ValidKey(key) Then Throw "Invalid select key "+key
					For Local existing:String=EachIn block.keys
						If existing=key Then Throw "Duplicate select key "+key+" for "+block.name
					Next
					If key="other" Then block.fallback=n
					block.keys:+[key]
					block.starts:+[stop+1]
					block.stops:+[0]
				End If
			Else If token.EndsWith(":select") Then
				If depth=stack.Length Then Throw "Select expressions nested too deeply"
				Local choice:TLocaleSelect=New TLocaleSelect
				choice.name=token[..token.Length-7]
				If Not ValidKey(choice.name) Or choice.name.Contains("-") Then Throw "Invalid select argument "+choice.name
				If value[stop+1..stop+3]<>"{:" Then Throw "Expected a branch after {"+token+"}"
				choice.first=i
				stack[depth]=choice
				depth:+1
				result:+[choice]
			End If
			i=stop+1
		Wend
		If depth Then Throw "Missing {:end} for "+stack[depth-1].name
		Return result
	End Function

	Rem
	bbdoc: Chooses the branch matching the named string argument.
	returns: Matching index or the fallback index for an absent, non-string or unknown value.
	param: Message arguments to search.
	End Rem
	Method Branch:Int(args:TMessageArg[])
		For Local arg:TMessageArg=EachIn args
			If Not arg Or arg.name<>name Then Continue
			If arg.kind=MESSAGE_ARG_STRING Then
				For Local i:Int=0 Until keys.Length
					If keys[i]=arg.value Then Return i
				Next
			End If
			Exit
		Next
		Return fallback
	End Method

	' Scan once, then skip entire subtrees outside the chosen branches.
	Rem
	bbdoc: Resolves nested selections while leaving ordinary placeholders for substitution.
	returns: Template containing only the selected branches.
	param: Template with select expressions.
	param: Named string arguments controlling the choices.
	End Rem
	Function Resolve:String(value:String,args:TMessageArg[])
		Local blocks:TLocaleSelect[]=Scan(value)
		If Not blocks Then Return value
		Return Slice(value,args,blocks,0,0,value.Length)
	End Function

	Private
	Function Slice:String(value:String,args:TMessageArg[],blocks:TLocaleSelect[],index:Int,start:Int,stop:Int)
		Local result:String
		While index<blocks.Length
			Local block:TLocaleSelect=blocks[index]
			If block.first>=stop Then Exit
			index:+1
			If block.first<start Then Continue
			Local slot:Int=block.Branch(args)
			result:+value[start..block.first]+Slice(value,args,blocks,index,block.starts[slot],block.stops[slot])
			start=block.last
		Wend
		Return result+value[start..stop]
	End Function
End Type
