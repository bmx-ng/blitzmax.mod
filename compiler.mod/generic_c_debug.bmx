' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"
Import "generic_c_types.bmx"
Import "generic_c_closures.bmx"
Import "generic_c_declarations.bmx"

Type TGenericCDebug
	Function EmbeddedGenericStructDescriptorName:String(ir:TCompilerGenericSpecializationIr)
		Return TGenericCTypes.EmbeddedGenericStructDescriptorAbiName(ir.specialization.readableAbiName)
	End Function

	Function EmbeddedGenericValueDescriptor:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not TGenericCTypes.EmbeddedGenericStructValueType(value, ir) Then Return "0"
		Return "&" + TGenericCTypes.EmbeddedGenericStructDescriptorAbiName(TGenericCTypes.StructAbiName(value, ir))
	End Function

	Function EmbeddedGenericStructContainsManagedFields:Int(ir:TCompilerGenericSpecializationIr)
		If Not ir Then Return False
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			If TGenericCTypes.ManagedReferenceType(genericField.semanticType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(genericField.semanticType, ir) Then Return True
		Next
		Return False
	End Function

	Function EmbeddedGenericNodeContainsManaged:Int(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr)
		If Not node Then Return False
		If TGenericCTypes.ManagedReferenceType(node.semanticType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(node.semanticType, ir) Then Return True
		For Local child:TGenericTemplateNode = EachIn node.children
			If EmbeddedGenericNodeContainsManaged(child, ir) Then Return True
		Next
		Return False
	End Function

	Function EmbeddedGenericIrNeedsRootFrames:Int(ir:TCompilerGenericSpecializationIr)
		If Not TGenericCTypes.EmbeddedTarget(ir) Then Return False
		If EmbeddedGenericStructContainsManagedFields(ir) Then Return True
		If ir.routine Then
			If TGenericCTypes.ManagedReferenceType(ir.routine.returnType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(ir.routine.returnType, ir) Or EmbeddedGenericNodeContainsManaged(ir.routine.body, ir) Then Return True
			For Local parameter:TGenericTemplateValueParameter = EachIn ir.routine.parameters
				If TGenericCTypes.ManagedReferenceType(parameter.semanticType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(parameter.semanticType, ir) Then Return True
			Next
		End If
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If TGenericCTypes.ManagedReferenceType(genericMethod.returnType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(genericMethod.returnType, ir) Or EmbeddedGenericNodeContainsManaged(genericMethod.body, ir) Then Return True
			For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
				If TGenericCTypes.ManagedReferenceType(parameter.semanticType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(parameter.semanticType, ir) Then Return True
			Next
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			If EmbeddedGenericNodeContainsManaged(constructor.body, ir) Then Return True
			For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
				If TGenericCTypes.ManagedReferenceType(parameter.semanticType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(parameter.semanticType, ir) Then Return True
			Next
		Next
		Return False
	End Function

	Function GenericDataDefinitions:TGenericTemplateNode[](ir:TCompilerGenericSpecializationIr)
		Local result:TGenericTemplateNode[]
		Local seen:TMap = New TMap
		If ir.routine Then CollectGenericDataDefinitions(ir.routine.body, result, seen)
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			If Not constructor.declaringSpecialization Or constructor.declaringSpecialization = ir.specialization Then CollectGenericDataDefinitions(constructor.body, result, seen)
		Next
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If Not irMethod.declaringSpecialization Or irMethod.declaringSpecialization = ir.specialization Then CollectGenericDataDefinitions(irMethod.body, result, seen)
		Next
		For Local index:Int = 1 Until result.length
			Local value:TGenericTemplateNode = result[index]
			Local position:Int = index - 1
			While position >= 0 And GenericDataSourceKey(result[position]) > GenericDataSourceKey(value)
				result[position + 1] = result[position]
				position :- 1
			Wend
			result[position + 1] = value
		Next
		Return result
	End Function

	Function CollectGenericDataDefinitions(node:TGenericTemplateNode, result:TGenericTemplateNode[] Var, seen:TMap)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_DATA And node.identity = "define" Then
			Local key:String = GenericDataSourceKey(node)
			If Not seen.Contains(key) Then result :+ [node]; seen.Insert(key, node)
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectGenericDataDefinitions(child, result, seen)
		Next
	End Function

	Function GenericDataSourceKey:String(node:TGenericTemplateNode)
		If Not node Or Not node.source Then Return node.valueText
		Local offset:String = String(node.source.start)
		While offset.length < 16
			offset = "0" + offset
		Wend
		Return node.source.path.ToLower() + ":" + offset
	End Function

	Function GenericDataDefinitionIndex:Int(ir:TCompilerGenericSpecializationIr, identity:String)
		Local itemIndex:Int
		For Local definition:TGenericTemplateNode = EachIn GenericDataDefinitions(ir)
			If definition.valueText = identity Then Return itemIndex
			itemIndex :+ definition.children.length
		Next
		Return -1
	End Function

	Function CollectGenericDebugLocals(node:TGenericTemplateNode, declarations:TGenericTemplateNode[] Var, seen:TMap)
		If Not node Then Return
		' A nested literal owns a separate debugger frame and lexical scope.
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return
		If node.kind = TEMPLATE_NODE_DECLARATION Then
			Local key:String = node.valueText.ToLower() + ":" + TGenericCTypes.SourceIdentity(node)
			If Not seen.Contains(key) Then
				seen.Insert(key, node)
				declarations :+ [node]
			End If
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectGenericDebugLocals(child, declarations, seen)
		Next
	End Function

	Function GenericDebugTypeTag:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not value Then Return "?"
		Select value.kind
			Case TEMPLATE_TYPE_POINTER
				Local pointerElementTag:String = GenericDebugTypeTag(value.elementType, ir)
				If pointerElementTag = "?" Then Return "?"
				Return "*" + pointerElementTag
			Case TEMPLATE_TYPE_ARRAY
				Local elementTag:String = GenericDebugTypeTag(value.elementType, ir)
				If elementTag = "?" Then Return "?"
				Local rankTag:String = "["
				For Local rankIndex:Int = 1 Until value.rank
					rankTag :+ ","
				Next
				Return rankTag + "]" + elementTag
			Case TEMPLATE_TYPE_STATIC_ARRAY
				Local elementTag:String = GenericDebugTypeTag(value.elementType, ir)
				If elementTag = "?" Then Return "?"
				Return "[" + value.staticArrayLength + "]" + elementTag
			Case TEMPLATE_TYPE_CALLABLE
				Local callableTag:String = "("
				For Local callableIndex:Int = 0 Until value.arguments.length
					If callableIndex Then callableTag :+ ","
					If callableIndex < value.callableParameterModes.length And value.callableParameterModes[callableIndex] = PARAMETER_PASS_VAR Then callableTag :+ "&"
					Local callableParameterTag:String = GenericDebugTypeTag(value.arguments[callableIndex], ir)
					If callableParameterTag = "?" Then Return "?"
					callableTag :+ callableParameterTag
				Next
				callableTag :+ ")"
				If value.elementType And Not TGenericCTypes.VoidType(value.elementType) Then
					Local callableReturnTag:String = GenericDebugTypeTag(value.elementType, ir)
					If callableReturnTag = "?" Then Return "?"
					callableTag :+ callableReturnTag
				End If
				Return callableTag
			Case TEMPLATE_TYPE_CLOSURE
				Local result:String = "!("
				For Local index:Int = 0 Until value.arguments.length
					If index Then result :+ ","
					If index < value.callableParameterModes.length And value.callableParameterModes[index] = PARAMETER_PASS_VAR Then result :+ "&"
					Local parameterTag:String = GenericDebugTypeTag(value.arguments[index], ir)
					If parameterTag = "?" Then Return "?"
					result :+ parameterTag
				Next
				result :+ ")"
				If value.elementType And Not TGenericCTypes.VoidType(value.elementType) Then
					Local returnTag:String = GenericDebugTypeTag(value.elementType, ir)
					If returnTag = "?" Then Return "?"
					result :+ returnTag
				End If
				Return result
			Case TEMPLATE_TYPE_NAMED
				If value.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then Return "@" + value.CanonicalName()
				If value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Then Return "*#" + value.CanonicalName()
				If value.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return "/" + value.CanonicalName()
				Return ":" + value.CanonicalName()
		End Select
		If value.kind = TEMPLATE_TYPE_BUILTIN Then
			Select value.symbolName.ToLower()
				Case "byte" Return "b"
				Case "short" Return "s"
				Case "int" Return "i"
				Case "uint" Return "u"
				Case "long" Return "l"
				Case "ulong" Return "y"
				Case "longint" Return "v"
				Case "ulongint" Return "e"
				Case "size_t" Return "t"
				Case "wparam" Return "W"
				Case "lparam" Return "X"
				Case "float" Return "f"
				Case "double" Return "d"
				Case "float64" Return "h"
				Case "int128" Return "j"
				Case "float128" Return "k"
				Case "double128" Return "m"
				Case "string" Return "$"
				Case "object" Return ":Object"
			End Select
		End If
		Local referenced:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
		If referenced Then
			If referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then Return "@" + referenced.artifact.identity.qualifiedName
			If referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then Return "*#" + referenced.artifact.identity.qualifiedName
			Return ":" + referenced.artifact.identity.qualifiedName
		End If
		Return "?"
	End Function

	Function CheckedGenericDebugTypeTag:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr, variableName:String, diagnostics:TCompilerDiagnostic[] Var)
		Local tag:String = GenericDebugTypeTag(value, ir)
		If tag <> "?" Then Return tag
		diagnostics :+ [TCompilerDiagnostic.Create("BMXC2084", TBccMessages.GenericDebugVariableCompleteTypetagGenericSpecialization(variableName, ir.specialization.key.CanonicalName()))]
		Return ""
	End Function

	Function EmitGenericDebugFunctionScope:String(body:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, declarations:TGenericTemplateNode[] Var, indent:String, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Or Not ir.specialization Or Not ir.specialization.debugInstrumentation Or Not ownerMethod Then Return ""
		CollectGenericDebugLocals(body, declarations, New TMap)
		Local currentDeclarations:TGenericTemplateNode[] = declarations
		Local debugNames:TMap = New TMap
		Local additionalCaptures:TCompilerGenericClosureCaptureIr[]
		For Local parameter:TGenericTemplateValueParameter = EachIn ownerMethod.parameters
			debugNames.Insert(parameter.name.ToLower(), parameter)
		Next
		For Local declaration:TGenericTemplateNode = EachIn currentDeclarations
			debugNames.Insert(declaration.valueText.ToLower(), declaration)
		Next
		If ownerMethod.receiverType And Not ownerMethod.isStatic And Not ownerMethod.isTypeFunction Then debugNames.Insert("self", ownerMethod)
		For Local capture:TCompilerGenericClosureCaptureIr = EachIn ownerMethod.closureCaptures
			Local debugCapture:TCompilerGenericClosureCaptureIr = TGenericCClosures.ClosureCaptureForName(ownerMethod, capture.name)
			If Not debugCapture Or debugNames.Contains(debugCapture.name.ToLower()) Then Continue
			If Not TGenericCClosures.ClosureCaptureExpression(ownerMethod, debugCapture).length Then Continue
			debugNames.Insert(debugCapture.name.ToLower(), debugCapture)
			additionalCaptures :+ [debugCapture]
		Next
		Local declarationCount:Int = declarations.length + ownerMethod.parameters.length + additionalCaptures.length
		If ownerMethod.receiverType And Not ownerMethod.isStatic And Not ownerMethod.isTypeFunction Then declarationCount :+ 1
		Local result:TStringBuilder = New TStringBuilder(2048)
		For Local declaration:TGenericTemplateNode = EachIn currentDeclarations
			If TGenericSpecializationSupport.IsRoutineGlobal(declaration) Or TGenericCClosures.ClosureCaptureForName(ownerMethod, declaration.valueText) Then Continue
			Local name:String = GenericLocalName(declaration, ir)
			If declaration.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
				result.Append(indent + TGenericCTypes.CStorageDeclaration(declaration.semanticType, name, ir) + " = {0};~n")
			Else
				result.Append(indent + TGenericCTypes.CValueDeclaration(declaration.semanticType, name, ir) + " = " + TGenericCTypes.DefaultValue(declaration.semanticType, ir) + ";~n")
			End If
		Next
		result.Append(indent + "struct { unsigned int kind; const char *name; BBDebugDecl decls[" + (declarationCount + 1) + "]; } bmx_generic_debug_scope = {~n")
		Local scopeName:String = ownerMethod.debugName
		If Not scopeName.length Then scopeName = ownerMethod.name
		result.Append(indent + "    BBDEBUGSCOPE_FUNCTION, " + TGenericCTypes.CQuoted(scopeName) + ", {~n")
		If ownerMethod.receiverType And Not ownerMethod.isStatic And Not ownerMethod.isTypeFunction Then
			Local receiverAddress:String = "&self"
			If ownerMethod.receiverIsStruct Then receiverAddress = "self"
			Local receiverTag:String = CheckedGenericDebugTypeTag(ownerMethod.receiverType, ir, "Self", diagnostics)
			If receiverTag.length Then result.Append(indent + "        { BBDEBUGDECL_LOCAL, ~qSelf~q, ~q" + receiverTag + "~q, .var_address = " + receiverAddress + ", .reflection_wrapper = 0 },~n")
		End If
		For Local parameter:TGenericTemplateValueParameter = EachIn ownerMethod.parameters
			Local kind:String = "BBDEBUGDECL_LOCAL"
			Local tag:String = CheckedGenericDebugTypeTag(parameter.semanticType, ir, parameter.name, diagnostics)
			If Not tag.length Then Continue
			If parameter.passingMode = PARAMETER_PASS_VAR Then kind = "BBDEBUGDECL_VARPARAM"; tag = "&" + tag
			Local parameterAddress:String = "&" + TCompilerAbiNamer.Sanitize(parameter.name)
			Local capture:TCompilerGenericClosureCaptureIr = TGenericCClosures.ClosureCaptureForName(ownerMethod, parameter.name)
			If capture Then parameterAddress = "&" + TGenericCClosures.ClosureCaptureExpression(ownerMethod, capture)
			result.Append(indent + "        { " + kind + ", " + TGenericCTypes.CQuoted(parameter.name) + ", " + TGenericCTypes.CQuoted(tag) + ", .var_address = " + parameterAddress + ", .reflection_wrapper = 0 },~n")
		Next
		For Local declaration:TGenericTemplateNode = EachIn currentDeclarations
			Local localAddress:String = "&" + GenericLocalName(declaration, ir)
			Local capture:TCompilerGenericClosureCaptureIr = TGenericCClosures.ClosureCaptureForName(ownerMethod, declaration.valueText)
			If capture Then localAddress = "&" + TGenericCClosures.ClosureCaptureExpression(ownerMethod, capture)
			If TGenericSpecializationSupport.IsRoutineGlobal(declaration) Then localAddress = "&" + TGenericCClosures.RoutineGlobalStorageName(declaration)
			Local tag:String = CheckedGenericDebugTypeTag(declaration.semanticType, ir, declaration.valueText, diagnostics)
			If tag.length Then result.Append(indent + "        { BBDEBUGDECL_LOCAL, " + TGenericCTypes.CQuoted(declaration.valueText) + ", " + TGenericCTypes.CQuoted(tag) + ", .var_address = " + localAddress + ", .reflection_wrapper = 0 },~n")
		Next
		For Local capture:TCompilerGenericClosureCaptureIr = EachIn additionalCaptures
			Local tag:String = CheckedGenericDebugTypeTag(capture.semanticType, ir, capture.name, diagnostics)
			If tag.length Then result.Append(indent + "        { BBDEBUGDECL_LOCAL, " + TGenericCTypes.CQuoted(capture.name) + ", " + TGenericCTypes.CQuoted(tag) + ", .var_address = &" + TGenericCClosures.ClosureCaptureExpression(ownerMethod, capture) + ", .reflection_wrapper = 0 },~n")
		Next
		result.Append(indent + "        { BBDEBUGDECL_END, 0, 0, .var_address = 0, .reflection_wrapper = 0 }~n")
		result.Append(indent + "    }~n" + indent + "};~n")
		result.Append(indent + "bbOnDebugEnterScope((BBDebugScope *)&bmx_generic_debug_scope);~n")
		Return result.ToString()
	End Function

	Function EmitGenericDebugLeave:String(ir:TCompilerGenericSpecializationIr, indent:String)
		If ir And ir.specialization And ir.specialization.debugInstrumentation Then Return indent + "bbOnDebugLeaveScope();~n"
		Return ""
	End Function

	Function EmbeddedGenericRootSlot:String(value:TTemplateTypeReference, address:String, ir:TCompilerGenericSpecializationIr)
		If TGenericCTypes.StringTemplateType(value) Then Return "{ (void *)(" + address + "), BMX_EMBEDDED_ROOT_STRING, 0 }"
		If value And value.kind = TEMPLATE_TYPE_ARRAY Then Return "{ (void *)(" + address + "), BMX_EMBEDDED_ROOT_ARRAY, 0 }"
		If TGenericCTypes.EmbeddedGenericStructValueType(value, ir) Then Return "{ (void *)(" + address + "), BMX_EMBEDDED_ROOT_STRUCT, " + EmbeddedGenericValueDescriptor(value, ir) + " }"
		If TGenericCTypes.ManagedReferenceType(value, ir) Then Return "{ (void *)(" + address + "), BMX_EMBEDDED_ROOT_OBJECT, 0 }"
		Return ""
	End Function

	Function CollectEmbeddedGenericRootLocals(node:TGenericTemplateNode, declarations:TGenericTemplateNode[] Var, seen:TMap, ir:TCompilerGenericSpecializationIr)
		If Not node Or node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return
		If node.kind = TEMPLATE_NODE_DECLARATION And Not TGenericSpecializationSupport.IsRoutineGlobal(node) And (TGenericCTypes.ManagedReferenceType(node.semanticType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(node.semanticType, ir)) Then
			' Rooted locals are hoisted to one C function scope. Source branches may
			' retain the same BlitzMax local name as separate declaration records;
			' their generated storage is intentionally shared across those branches.
			Local key:String = GenericLocalName(node, ir).ToLower()
			If Not seen.Contains(key) Then
				seen.Insert(key, node)
				declarations :+ [node]
			End If
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectEmbeddedGenericRootLocals(child, declarations, seen, ir)
		Next
	End Function

	Function EmitEmbeddedGenericRootFrameSetup:String(ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, rootLocals:TGenericTemplateNode[], locals:TMap, indent:String, structValueAddress:String = "", arrayTemporaries:TMap = Null)
		If Not EmbeddedGenericIrNeedsRootFrames(ir) Then Return ""
		Local slots:String[]
		If ir.isStruct And structValueAddress.length And EmbeddedGenericStructContainsManagedFields(ir) Then
			slots :+ ["{ (void *)(" + structValueAddress + "), BMX_EMBEDDED_ROOT_STRUCT, &" + EmbeddedGenericStructDescriptorName(ir) + " }"]
		Else If ir.isStruct And ownerMethod And Not ownerMethod.isStatic And EmbeddedGenericStructContainsManagedFields(ir) Then
			slots :+ ["{ (void *)self, BMX_EMBEDDED_ROOT_STRUCT, &" + EmbeddedGenericStructDescriptorName(ir) + " }"]
		Else If Not ir.isStruct And ownerMethod And ownerMethod.receiverType And Not ownerMethod.isStatic And Not ownerMethod.isTypeFunction Then
			slots :+ ["{ (void *)&self, BMX_EMBEDDED_ROOT_OBJECT, 0 }"]
		End If
		If ownerMethod Then
			For Local parameter:TGenericTemplateValueParameter = EachIn ownerMethod.parameters
				If Not TGenericCTypes.ManagedReferenceType(parameter.semanticType, ir) And Not TGenericCTypes.EmbeddedGenericStructValueType(parameter.semanticType, ir) Then Continue
				Local parameterName:String = TCompilerAbiNamer.Sanitize(parameter.name)
				If structValueAddress.length Then parameterName = TGenericCDeclarations.StructConstructorParameterName(parameter.name)
				Local address:String = "&" + parameterName
				If parameter.passingMode = PARAMETER_PASS_VAR Then address = parameterName
				Local slot:String = EmbeddedGenericRootSlot(parameter.semanticType, address, ir)
				If slot.length Then slots :+ [slot]
			Next
		End If
		For Local declaration:TGenericTemplateNode = EachIn rootLocals
			Local name:String = GenericLocalName(declaration, ir)
			locals.Insert(declaration.valueText.ToLower(), name)
			Local slot:String = EmbeddedGenericRootSlot(declaration.semanticType, "&" + name, ir)
			If slot.length Then slots :+ [slot]
		Next
		If arrayTemporaries Then
			For Local temporary:TGenericTemplateNode = EachIn arrayTemporaries.Values()
				Select temporary.kind
					Case TEMPLATE_NODE_ARRAY_LITERAL
						slots :+ ["{ (void *)&" + ArrayLiteralTemporaryName(temporary) + ", BMX_EMBEDDED_ROOT_ARRAY, 0 }"]
					Case TEMPLATE_NODE_OPERATOR
						If temporary.valueText = "+" And temporary.semanticType And temporary.semanticType.kind = TEMPLATE_TYPE_ARRAY Then slots :+ ["{ (void *)&" + ArrayConcatTemporaryName(temporary) + ", BMX_EMBEDDED_ROOT_ARRAY, 0 }"]
					Case TEMPLATE_NODE_ARRAY_SLICE, TEMPLATE_NODE_ARRAY_ELEMENT
						If temporary.identity.StartsWith("materialized-receiver") And temporary.children.length Then
							Local receiverSlot:String = EmbeddedGenericRootSlot(temporary.children[0].semanticType, "&" + ArrayReceiverTemporaryName(temporary), ir)
							If receiverSlot.length Then slots :+ [receiverSlot]
						End If
					Case TEMPLATE_NODE_CALL
						If temporary.identity.Contains("materialized-receiver:") And temporary.children.length Then
							Local receiverSlot:String = EmbeddedGenericRootSlot(temporary.children[0].semanticType, "&" + CallReceiverTemporaryName(temporary), ir)
							If receiverSlot.length Then slots :+ [receiverSlot]
						End If
				End Select
			Next
		End If
		Local result:String = indent + "BMXEmbeddedRootFrame bmx_embedded_generic_root_frame;~n"
		If slots.length Then
			result :+ indent + "BMXEmbeddedRootSlot bmx_embedded_generic_root_slots[" + slots.length + "] = { "
			For Local index:Int = 0 Until slots.length
				If index Then result :+ ", "
				result :+ slots[index]
			Next
			result :+ " };~n"
			result :+ indent + "bmx_embedded_root_frame_enter(&bmx_embedded_generic_root_frame, bmx_embedded_generic_root_slots, " + slots.length + ");~n"
		Else
			result :+ indent + "bmx_embedded_root_frame_enter(&bmx_embedded_generic_root_frame, 0, 0);~n"
		End If
		Return result
	End Function

	Function EmitEmbeddedGenericRootFrameLeave:String(ir:TCompilerGenericSpecializationIr, indent:String)
		If EmbeddedGenericIrNeedsRootFrames(ir) Then Return indent + "bmx_embedded_root_frame_leave(&bmx_embedded_generic_root_frame);~n"
		Return ""
	End Function

	Function ArrayLiteralTemporaryName:String(node:TGenericTemplateNode)
		Local identity:String = node.identity
		If Not identity.length Then identity = TGenericCTypes.SourceIdentity(node)
		Return "bmx_array_" + TCompilerAbiNamer.Sanitize(identity)
	End Function

	Function ArrayConcatTemporaryName:String(node:TGenericTemplateNode)
		Local identity:String = node.identity
		If Not identity.length Then identity = TGenericCTypes.SourceIdentity(node)
		Return "bmx_array_concat_" + TCompilerAbiNamer.Sanitize(identity)
	End Function

	Function ArrayReceiverTemporaryName:String(node:TGenericTemplateNode)
		Local identity:String = node.identity
		If Not identity.length Then identity = TGenericCTypes.SourceIdentity(node)
		Return "bmx_array_receiver_" + TCompilerAbiNamer.Sanitize(identity)
	End Function

	Function CallReceiverTemporaryName:String(node:TGenericTemplateNode)
		Local identity:String = node.identity
		If Not identity.length Then identity = TGenericCTypes.SourceIdentity(node)
		Return "bmx_call_receiver_" + TCompilerAbiNamer.Sanitize(identity)
	End Function

	Function GenericCoverageEnabled:Int(ir:TCompilerGenericSpecializationIr)
		Return ir And ir.specialization And ir.specialization.configuration And ir.specialization.configuration.coverageInstrumentation
	End Function

	Function ResetGenericCoverage(ir:TCompilerGenericSpecializationIr)
		If ir Then ir.coverageFiles = New TCompilerGenericCoverageFile[0]
	End Function

	Function GenericCoverageFile:TCompilerGenericCoverageFile(ir:TCompilerGenericSpecializationIr, path:String)
		If Not ir Or Not path.length Then Return Null
		Local normalized:String = path.Replace("\", "/")
		For Local file:TCompilerGenericCoverageFile = EachIn ir.coverageFiles
			If file.path = normalized Then Return file
		Next
		Local file:TCompilerGenericCoverageFile = New TCompilerGenericCoverageFile
		file.path = normalized
		ir.coverageFiles :+ [file]
		Return file
	End Function

	Function AddGenericCoverageLine(ir:TCompilerGenericSpecializationIr, source:TTemplateSourceLocation)
		If Not GenericCoverageEnabled(ir) Or Not source Or Not source.path.length Or source.line <= 0 Then Return
		Local file:TCompilerGenericCoverageFile = GenericCoverageFile(ir, source.path)
		For Local line:Int = EachIn file.lines
			If line = source.line Then Return
		Next
		file.lines :+ [source.line]
	End Function

	Function AddGenericCoverageFunction(ir:TCompilerGenericSpecializationIr, name:String, source:TTemplateSourceLocation)
		If Not GenericCoverageEnabled(ir) Or Not name.length Or Not source Or Not source.path.length Or source.line <= 0 Then Return
		Local file:TCompilerGenericCoverageFile = GenericCoverageFile(ir, source.path)
		For Local known:TCompilerGenericCoverageFunction = EachIn file.functions
			If known.name = name And known.source.line = source.line Then Return
		Next
		Local coverageFunction:TCompilerGenericCoverageFunction = New TCompilerGenericCoverageFunction
		coverageFunction.name = name
		coverageFunction.source = source
		file.functions :+ [coverageFunction]
	End Function

	Function EmitGenericCoverageFunctionEntry:String(ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, indent:String)
		If Not GenericCoverageEnabled(ir) Or Not ownerMethod Or Not ownerMethod.source Or Not ownerMethod.source.path.length Or ownerMethod.source.line <= 0 Then Return ""
		Local name:String = TGenericCTypes.GenericCoverageFunctionName(ownerMethod, ir)
		If Not name.length Then Return ""
		AddGenericCoverageFunction(ir, name, ownerMethod.source)
		Return indent + "bbCoverageUpdateFunctionLineInfo(" + TGenericCTypes.CQuoted(ownerMethod.source.path.Replace("\", "/")) + ", " + TGenericCTypes.CQuoted(name) + ", " + ownerMethod.source.line + ");~n"
	End Function

	Function EmitGenericCoverageStatement:String(ir:TCompilerGenericSpecializationIr, node:TGenericTemplateNode, indent:String)
		If Not GenericCoverageEnabled(ir) Or Not node Or Not node.source Or Not node.source.path.length Or node.source.line <= 0 Then Return ""
		AddGenericCoverageLine(ir, node.source)
		Return indent + "bbCoverageUpdateLineInfo(" + TGenericCTypes.CQuoted(node.source.path.Replace("\", "/")) + ", " + node.source.line + ");~n"
	End Function

	Function EmitGenericCoverageCatalog:String(ir:TCompilerGenericSpecializationIr)
		If Not GenericCoverageEnabled(ir) Or Not ir.coverageFiles.length Then Return ""
		Local prefix:String = "bmx_generic_coverage_" + ir.specialization.identityDigest[..16]
		Local result:TStringBuilder = New TStringBuilder(2048)
		For Local fileIndex:Int = 0 Until ir.coverageFiles.length
			Local file:TCompilerGenericCoverageFile = ir.coverageFiles[fileIndex]
			If file.lines.length Then
				result.Append("static const int " + prefix + "_lines_" + fileIndex + "[] = {")
				For Local lineIndex:Int = 0 Until file.lines.length
					If lineIndex Then result.Append(", ")
					result.Append(file.lines[lineIndex])
				Next
				result.Append("};~n")
			End If
			If file.functions.length Then
				result.Append("static const BBCoverageFunctionInfo " + prefix + "_functions_" + fileIndex + "[] = {~n")
				For Local coverageFunction:TCompilerGenericCoverageFunction = EachIn file.functions
					result.Append("    { " + TGenericCTypes.CQuoted(coverageFunction.name) + ", " + coverageFunction.source.line + " },~n")
				Next
				result.Append("};~n")
			End If
		Next
		result.Append("static BBCoverageFileInfo " + prefix + "_files[] = {~n")
		For Local fileIndex:Int = 0 Until ir.coverageFiles.length
			Local file:TCompilerGenericCoverageFile = ir.coverageFiles[fileIndex]
			Local linesName:String = "NULL"
			Local functionsName:String = "NULL"
			If file.lines.length Then linesName = prefix + "_lines_" + fileIndex
			If file.functions.length Then functionsName = prefix + "_functions_" + fileIndex
			result.Append("    { " + TGenericCTypes.CQuoted(file.path) + ", " + linesName + ", " + file.lines.length + ", NULL, " + functionsName + ", " + file.functions.length + ", NULL },~n")
		Next
		result.Append("    { NULL, NULL, 0, NULL, NULL, 0, NULL }~n};~n~n")
		Return result.ToString()
	End Function

	Function GenericCoverageRegistrationName:String(ir:TCompilerGenericSpecializationIr)
		If Not ir Or Not ir.specialization Then Return ""
		Return ir.specialization.readableAbiName + "_register_coverage"
	End Function

	Function EmitGenericCoverageRegistration:String(ir:TCompilerGenericSpecializationIr)
		If Not GenericCoverageEnabled(ir) Then Return ""
		Local name:String = GenericCoverageRegistrationName(ir)
		Local registerCall:String
		If ir.coverageFiles.length Then
			Local prefix:String = "bmx_generic_coverage_" + ir.specialization.identityDigest[..16]
			registerCall = "        bbCoverageRegisterFile(" + prefix + "_files);~n"
		End If
		Return "void " + name + "(void) {~n    static int registered = 0;~n    if (!registered) {~n        registered = 1;~n" + registerCall + "    }~n}~n"
	End Function

	Function GenericLocalName:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr)
		If Not node Then Return "bmx_local_missing"
		Local result:String = "bmx_local_" + TCompilerAbiNamer.Sanitize(node.valueText)
		If Not ir Or Not ir.specialization Or Not ir.specialization.debugInstrumentation Then Return result
		Local identity:String = node.valueText.ToLower() + ":" + TGenericCTypes.SourceIdentity(node)
		Return result + "_" + TCompilerStableDigest.Sha256(identity)[..12]
	End Function
End Type
