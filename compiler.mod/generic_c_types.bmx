' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"

Type TGenericCTypes
	Function EmbeddedTarget:Int(ir:TCompilerGenericSpecializationIr)
		Return ir And ir.specialization And ir.specialization.configuration And CompilerEmbeddedTarget(ir.specialization.configuration.targetPlatform)
	End Function

	Function IsRoutineSpecialization:Int(node:TGenericSpecializationNode)
		Return node And node.artifact And node.artifact.identity And node.artifact.identity.declarationKind = GENERIC_DECLARATION_ROUTINE
	End Function

	Function SpecializationDisplayName:String(node:TGenericSpecializationNode)
		If Not node Or Not node.artifact Or Not node.artifact.identity Then Return ""
		Local result:String = node.artifact.identity.qualifiedName + "<"
		For Local index:Int = 0 Until node.key.typeArguments.length
			If index Then result :+ ","
			result :+ node.key.typeArguments[index].CanonicalName()
		Next
		Return result + ">"
	End Function

	Function EmbeddedGenericStructDescriptorAbiName:String(abiName:String)
		Return TCompilerAbiNamer.Sanitize(abiName) + "_pico_value_descriptor"
	End Function

	Function EmbeddedGenericStructValueType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not value Or value.kind <> TEMPLATE_TYPE_NAMED Or value.runtimeKind <> TEMPLATE_RUNTIME_STRUCT Then Return False
		Return StructAbiName(value, ir).length > 0
	End Function

	Function CQuoted:String(value:String)
		Return Chr(34) + value.Replace("\", "\\").Replace(Chr(34), "\" + Chr(34)) + Chr(34)
	End Function

	Function VoidType:Int(value:TTemplateTypeReference)
		Return value And value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = "void"
	End Function

	Function SourceIdentity:String(node:TGenericTemplateNode)
		If node And node.source Then Return String(node.source.start)
		Return "0"
	End Function

	Function GenericCoverageFunctionName:String(ownerMethod:TCompilerGenericMethodIr, ir:TCompilerGenericSpecializationIr)
		If Not ownerMethod Then Return ""
		If ownerMethod.coverageName.length Then Return ownerMethod.coverageName
		If ownerMethod.debugName.length Then
			ownerMethod.coverageName = ownerMethod.debugName
			If ownerMethod.source And ownerMethod.source.column > 0 Then ownerMethod.coverageName :+ " column " + ownerMethod.source.column
			Return ownerMethod.coverageName
		End If
		Local owner:TGenericSpecializationNode = ownerMethod.declaringSpecialization
		If Not owner And ir Then owner = ir.specialization
		Local ownerName:String = SpecializationDisplayName(owner)
		If ir And ir.isRoutine And ownerMethod = ir.routine Then
			ownerMethod.coverageName = ownerName
		Else If ownerMethod.name.ToLower() = "new" Then
			ownerMethod.coverageName = ownerName + ".New"
		Else If ownerName.length Then
			ownerMethod.coverageName = ownerName + "." + ownerMethod.name
		Else
			ownerMethod.coverageName = ownerMethod.name
		End If
		Return ownerMethod.coverageName
	End Function

	Function StructAbiName:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not value Then Return ""
		Local specialized:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
		If specialized And specialized.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then Return specialized.readableAbiName
		Return value.runtimeAbiName
	End Function

	Function IsObjectType:Int(value:TTemplateTypeReference)
		Return value And value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = "object"
	End Function

	Function IsNullType:Int(value:TTemplateTypeReference)
		Return value And value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = "null"
	End Function

	Function NullValueForType:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If EmbeddedTarget(ir) Then Return DefaultValue(value, ir)
		If value And value.kind = TEMPLATE_TYPE_ARRAY Then Return "&bbEmptyArray"
		If value And value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = "string" Then Return "&bbEmptyString"
		If ManagedReferenceType(value, ir) Then Return "((" + CType(value, ir) + ")&bbNullObject)"
		Return DefaultValue(value, ir)
	End Function

	Function ManagedReferenceType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not value Then Return False
		If IsObjectType(value) Then Return True
		If value.kind = TEMPLATE_TYPE_ARRAY Then Return True
		If value.kind = TEMPLATE_TYPE_CLOSURE Then Return True
		If value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = "string" Then Return True
		If value.kind <> TEMPLATE_TYPE_NAMED Then Return False
		If value.runtimeKind = TEMPLATE_RUNTIME_CLASS Or value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Then Return True
		Local referenced:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
		Return referenced And referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT
	End Function

	Function StructNullOperand:Int(node:TGenericTemplateNode)
		If node.kind <> TEMPLATE_NODE_OPERATOR Or node.children.length <> 2 Or (node.valueText <> "=" And node.valueText <> "<>") Then Return -1
		Local leftType:TTemplateTypeReference = node.children[0].semanticType
		Local rightType:TTemplateTypeReference = node.children[1].semanticType
		If leftType And leftType.runtimeKind = TEMPLATE_RUNTIME_STRUCT And IsNullType(rightType) Then Return 0
		If rightType And rightType.runtimeKind = TEMPLATE_RUNTIME_STRUCT And IsNullType(leftType) Then Return 1
		Return -1
	End Function

	Function StructComparisonTag:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr)
		If node.valueText <> "=" And node.valueText <> "<>" And node.valueText <> "struct-compare" Then Return ""
		Local leftType:TTemplateTypeReference = node.children[0].semanticType
		Local rightType:TTemplateTypeReference = node.children[1].semanticType
		If Not leftType Or Not rightType Or leftType.runtimeKind <> TEMPLATE_RUNTIME_STRUCT Or leftType.CanonicalName() <> rightType.CanonicalName() Then Return ""
		Return StructAbiName(leftType, ir)
	End Function

	Function ScalarIntegralType:Int(value:TTemplateTypeReference)
		If Not value Or value.kind <> TEMPLATE_TYPE_BUILTIN Then Return False
		Return TGenericCapabilityRules.HasCapability(TGenericCapabilityRules.KindForName(value.symbolName), GENERIC_CAPABILITY_INTEGRAL)
	End Function

	Function UnaryOperandsSupported:Int(operatorText:String, operand:TTemplateTypeReference)
		If Not TGenericSpecializationSupport.ScalarNumericType(operand) Then Return False
		Return TGenericCapabilityRules.UnarySupported(operatorText, TGenericCapabilityRules.KindForName(operand.symbolName))
	End Function

	Function BinaryOperandsSupported:Int(operatorText:String, left:TTemplateTypeReference, right:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		Local comparison:String = operatorText.ToLower()
		Local leftString:Int = left And left.kind = TEMPLATE_TYPE_BUILTIN And left.symbolName.ToLower() = "string"
		Local rightString:Int = right And right.kind = TEMPLATE_TYPE_BUILTIN And right.symbolName.ToLower() = "string"
		If leftString And rightString Then
			Select comparison
				Case "<", "<=", ">", ">=", "=", "<>" Return True
			End Select
		End If
		If comparison = "=" Or comparison = "<>" Then
			If left And right And left.kind = TEMPLATE_TYPE_NAMED And right.kind = TEMPLATE_TYPE_NAMED And left.runtimeKind = TEMPLATE_RUNTIME_ENUM And right.runtimeKind = TEMPLATE_RUNTIME_ENUM Then
				If left.CanonicalName() = right.CanonicalName() And TCompilerGenericSpecializationLowerer.EnumValueTypeSupported(left.runtimeValueType) Then Return True
			End If
			If ManagedReferenceType(left, ir) And ManagedReferenceType(right, ir) Then Return True
			If IsNullType(left) And ManagedReferenceType(right, ir) Then Return True
			If IsNullType(right) And ManagedReferenceType(left, ir) Then Return True
			If left And right And left.kind = TEMPLATE_TYPE_POINTER And right.kind = TEMPLATE_TYPE_POINTER Then Return left.CanonicalName() = right.CanonicalName()
			If IsNullType(left) And right And right.kind = TEMPLATE_TYPE_POINTER Then Return True
			If IsNullType(right) And left And left.kind = TEMPLATE_TYPE_POINTER Then Return True
		End If
		If Not TGenericSpecializationSupport.ScalarNumericType(left) Or Not TGenericSpecializationSupport.ScalarNumericType(right) Then Return False
		Local sharedCapability:Int = TGenericCapabilityRules.KindForName(left.symbolName) & TGenericCapabilityRules.KindForName(right.symbolName)
		Return TGenericCapabilityRules.BinarySupported(operatorText, sharedCapability)
	End Function

	Function CUnaryOperator:String(operatorText:String)
		Select operatorText.ToLower()
			Case "+", "-"
				Return operatorText
			Case "not"
				Return "!"
			Case "~~"
				Return "~~"
		End Select
		Return ""
	End Function

	Function CBinaryOperator:String(operatorText:String)
		Select operatorText.ToLower()
			Case "+", "-", "*", "/", "<", "<=", ">", ">=", "|", "&", "^"
				Return operatorText
			Case "~~"
				Return "^"
			Case "="
				Return "=="
			Case "<>"
				Return "!="
			Case "mod"
				Return "%"
			Case "shl"
				Return "<<"
			Case "shr", "sar"
				Return ">>"
			Case "and"
				Return "&&"
			Case "or"
				Return "||"
			Case "xor"
				Return "^"
		End Select
		Return ""
	End Function

	Function CAssignmentOperator:String(operatorText:String)
		Select operatorText.ToLower()
			Case "=" Return "="
			Case ":+" Return "+="
			Case ":-" Return "-="
			Case ":*" Return "*="
			Case ":/" Return "/="
			Case ":~~" Return "^="
		End Select
		Return ""
	End Function

	Function StableArrayCompoundTarget:Int(node:TGenericTemplateNode)
		If Not node Then Return False
		If node.kind = TEMPLATE_NODE_NAME Or node.kind = TEMPLATE_NODE_SELF Then Return True
		If node.kind <> TEMPLATE_NODE_MEMBER Then Return False
		If Not node.children.length Then Return True
		Return node.children.length = 1 And StableArrayCompoundTarget(node.children[0])
	End Function

	Function ArrayElementEncoding:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If Not value Then Return ""
		If value.kind = TEMPLATE_TYPE_CLOSURE Then
			Local result:String = "!("
			For Local index:Int = 0 Until value.arguments.length
				If index Then result :+ ","
				If index < value.callableParameterModes.length And value.callableParameterModes[index] = PARAMETER_PASS_VAR Then result :+ "&"
				Local parameterEncoding:String = ArrayElementEncoding(value.arguments[index], ir)
				If Not parameterEncoding.length Then Return ""
				result :+ parameterEncoding
			Next
			result :+ ")"
			If value.elementType And Not VoidType(value.elementType) Then
				Local returnEncoding:String = ArrayElementEncoding(value.elementType, ir)
				If Not returnEncoding.length Then Return ""
				result :+ returnEncoding
			End If
			Return result
		End If
		If value.kind = TEMPLATE_TYPE_POINTER Then Return "*" + ArrayElementEncoding(value.elementType, ir)
		If value.kind = TEMPLATE_TYPE_ARRAY Then
			Local brackets:String = "["
			For Local index:Int = 1 Until value.rank
				brackets :+ ","
			Next
			Return brackets + "]" + ArrayElementEncoding(value.elementType, ir)
		End If
		If value.kind = TEMPLATE_TYPE_NAMED Then
			Local referenced:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
			If referenced And referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT Then Return ":" + referenced.readableAbiName
			If value.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return "/" + value.symbolName
			If value.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then Return "@" + value.symbolName
			If value.runtimeKind = TEMPLATE_RUNTIME_CLASS Or value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Then Return ":" + value.symbolName
			Return ""
		End If
		If value.kind <> TEMPLATE_TYPE_BUILTIN Then Return ""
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
			Case "float" Return "f"
			Case "double" Return "d"
			Case "string" Return "$"
			Case "object" Return ":Object"
		End Select
		Return ""
	End Function

	Function ReferencedRoutineCall:TGenericSpecializationNode(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr)
		If Not node Or Not ir Or Not node.referencedSymbol Or Not node.children.length Then Return Null
		Local arguments:TGenericTemplateNode = node.children[0]
		For Local candidate:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If Not candidate.artifact.identity Or candidate.artifact.identity.declarationKind <> GENERIC_DECLARATION_ROUTINE Then Continue
			If candidate.artifact.identity.qualifiedName.ToLower() <> node.referencedSymbol.qualifiedName.ToLower() Then Continue
			If candidate.artifact.identity.moduleName.length And node.referencedSymbol.moduleName.length And candidate.artifact.identity.moduleName.ToLower() <> node.referencedSymbol.moduleName.ToLower() Then Continue
			If node.referencedSymbol.overloadKey.length And candidate.artifact.identity.signatureKey.ToLower() <> node.referencedSymbol.overloadKey.ToLower() Then Continue
			If candidate.key.typeArguments.length <> arguments.children.length Then Continue
			Local matches:Int = True
			For Local index:Int = 0 Until candidate.key.typeArguments.length
				If Not arguments.children[index].semanticType Or candidate.key.typeArguments[index].CanonicalName() <> arguments.children[index].semanticType.CanonicalName() Then matches = False; Exit
			Next
			If matches And candidate.artifact.isMethod Then
				If node.children.length < 2 Or Not node.children[1].semanticType Or node.children[1].semanticType.arguments.length <> candidate.key.containingTypeArguments.length Then
					matches = False
				Else
					For Local index:Int = 0 Until candidate.key.containingTypeArguments.length
						If candidate.key.containingTypeArguments[index].CanonicalName() <> node.children[1].semanticType.arguments[index].CanonicalName() Then matches = False; Exit
					Next
				End If
			End If
			If matches Then Return candidate
		Next
		Return Null
	End Function

	Function CType:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If Not value Then Return ""
		If value.kind = TEMPLATE_TYPE_POINTER Then
			Local elementCType:String = CType(value.elementType, ir)
			If elementCType.length Then Return elementCType + " *"
			Return ""
		End If
		If value.kind = TEMPLATE_TYPE_ARRAY Then
			If EmbeddedTarget(ir) Then Return "BMXEmbeddedArray *"
			Return "BBARRAY"
		End If
		If value.kind = TEMPLATE_TYPE_STATIC_ARRAY Then Return CType(value.elementType, ir) + " *"
		If value.kind = TEMPLATE_TYPE_CALLABLE Then Return "BBFuncPtr"
		If value.kind = TEMPLATE_TYPE_CLOSURE Then
			If EmbeddedTarget(ir) Then Return "BMXEmbeddedClosure *"
			Return "BBClosure *"
		End If
		If value.kind = TEMPLATE_TYPE_NAMED Then
			Local referenced:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
			If referenced Then
				If referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then
					If EmbeddedTarget(ir) Then Return "BMXEmbeddedObject *"
					Return "BBOBJECT"
				End If
				If referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then Return "struct " + referenced.readableAbiName
				If EmbeddedTarget(ir) Then Return "struct " + referenced.readableAbiName + "_obj *"
				Return "struct " + referenced.readableAbiName + "_obj *"
			End If
			If value.runtimeKind = TEMPLATE_RUNTIME_CLASS And value.runtimeAbiName.length Then
				If value.runtimeAbiName = "bbObjectClass" Then
					If EmbeddedTarget(ir) Then Return "BMXEmbeddedObject *"
					Return "BBOBJECT"
				End If
				Return "struct " + value.runtimeAbiName + "_obj *"
			End If
			If value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE And value.runtimeAbiName.length Then
				If EmbeddedTarget(ir) Then Return "BMXEmbeddedObject *"
				Return "BBOBJECT"
			End If
			If value.runtimeKind = TEMPLATE_RUNTIME_STRUCT And value.runtimeAbiName.length Then Return "struct " + value.runtimeAbiName
			If value.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return BuiltinCType(value.runtimeValueType, ir)
			Return ""
		End If
		If value.kind <> TEMPLATE_TYPE_BUILTIN Then Return ""
		If EmbeddedTarget(ir) Then
			Select value.symbolName.ToLower()
				Case "void" Return "void"
				Case "byte" Return "uint8_t"
				Case "short" Return "uint16_t"
				Case "int" Return "int32_t"
				Case "uint" Return "uint32_t"
				Case "long" Return "int64_t"
				Case "ulong" Return "uint64_t"
				Case "longint" Return "long"
				Case "ulongint" Return "unsigned long"
				Case "size_t" Return "size_t"
				Case "float" Return "float"
				Case "double" Return "double"
				Case "string" Return "const BMXEmbeddedString *"
				Case "object" Return "BMXEmbeddedObject *"
			End Select
			Return ""
		End If
		Select value.symbolName.ToLower()
			Case "void" Return "void"
			Case "byte" Return "BBBYTE"
			Case "short" Return "BBSHORT"
			Case "int" Return "BBINT"
			Case "uint" Return "BBUINT"
			Case "long" Return "BBLONG"
			Case "ulong" Return "BBULONG"
			Case "longint" Return "BBLONGINT"
			Case "ulongint" Return "BBULONGINT"
			Case "size_t" Return "BBSIZET"
			Case "float" Return "BBFLOAT"
			Case "double" Return "BBDOUBLE"
			Case "string" Return "BBSTRING"
			Case "object" Return "BBOBJECT"
		End Select
		Return ""
	End Function

	Function CValueDeclaration:String(value:TTemplateTypeReference, name:String, ir:TCompilerGenericSpecializationIr = Null, passingMode:Int = PARAMETER_PASS_VALUE)
		If value And value.kind = TEMPLATE_TYPE_CALLABLE Then
			Local result:String = CType(value.elementType, ir) + " (*"
			If passingMode = PARAMETER_PASS_VAR Then result :+ "*"
			result :+ name + ")(" + CallableCParameterList(value, ir) + ")"
			Return result
		End If
		Local result:String = CType(value, ir)
		If passingMode = PARAMETER_PASS_VAR Then result :+ " *"
		If name.length Then result :+ " " + name
		Return result
	End Function

	Function CFunctionDeclaration:String(returnType:TTemplateTypeReference, name:String, parameters:String, ir:TCompilerGenericSpecializationIr = Null, prefix:String = "")
		If returnType And returnType.kind = TEMPLATE_TYPE_CALLABLE Then
			Return prefix + CType(returnType.elementType, ir) + " (*" + name + "(" + parameters + "))(" + CallableCParameterList(returnType, ir) + ")"
		End If
		Return prefix + CType(returnType, ir) + " " + name + "(" + parameters + ")"
	End Function

	Function CFunctionPointerDeclaration:String(returnType:TTemplateTypeReference, name:String, parameters:String, ir:TCompilerGenericSpecializationIr = Null)
		If returnType And returnType.kind = TEMPLATE_TYPE_CALLABLE Then
			Return CType(returnType.elementType, ir) + " (*(*" + name + ")(" + parameters + "))(" + CallableCParameterList(returnType, ir) + ")"
		End If
		Return CType(returnType, ir) + " (*" + name + ")(" + parameters + ")"
	End Function

	Function CStorageDeclaration:String(value:TTemplateTypeReference, name:String, ir:TCompilerGenericSpecializationIr = Null)
		If value And value.kind = TEMPLATE_TYPE_STATIC_ARRAY Then Return CType(value.elementType, ir) + " " + name + "[" + value.staticArrayLength + "]"
		Return CValueDeclaration(value, name, ir)
	End Function

	Function CallableCParameterList:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If Not value Or value.kind <> TEMPLATE_TYPE_CALLABLE Or Not value.arguments.length Then Return "void"
		Local result:String
		For Local index:Int = 0 Until value.arguments.length
			If index Then result :+ ", "
			Local parameterName:String = "p" + index
			Local mode:Int = PARAMETER_PASS_VALUE
			If index < value.callableParameterModes.length Then mode = value.callableParameterModes[index]
			result :+ CValueDeclaration(value.arguments[index], parameterName, ir, mode)
		Next
		Return result
	End Function

	Function BuiltinCType:String(value:String, ir:TCompilerGenericSpecializationIr = Null)
		If EmbeddedTarget(ir) Then
			Select value.ToLower()
				Case "byte" Return "uint8_t"
				Case "short" Return "uint16_t"
				Case "int" Return "int32_t"
				Case "uint" Return "uint32_t"
				Case "long" Return "int64_t"
				Case "ulong" Return "uint64_t"
				Case "longint" Return "long"
				Case "ulongint" Return "unsigned long"
				Case "size_t" Return "size_t"
			End Select
			Return ""
		End If
		Select value.ToLower()
			Case "byte" Return "BBBYTE"
			Case "short" Return "BBSHORT"
			Case "int" Return "BBINT"
			Case "uint" Return "BBUINT"
			Case "long" Return "BBLONG"
			Case "ulong" Return "BBULONG"
			Case "longint" Return "BBLONGINT"
			Case "ulongint" Return "BBULONGINT"
			Case "size_t" Return "BBSIZET"
		End Select
		Return ""
	End Function

	Function DefaultValue:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If value And value.kind = TEMPLATE_TYPE_POINTER Then Return "((" + CType(value, ir) + ")0)"
		If value And value.kind = TEMPLATE_TYPE_CALLABLE Then
			Return "((union { BBFuncPtr source; " + CValueDeclaration(value, "target", ir) + "; }){ .source = &brl_blitz_NullFunctionError }.target)"
		End If
		If value And value.kind = TEMPLATE_TYPE_CLOSURE Then
			If EmbeddedTarget(ir) Then Return "((BMXEmbeddedClosure *)&bmx_embedded_null_object)"
			Return "((BBClosure *)&bbNullObject)"
		End If
		If value And value.kind = TEMPLATE_TYPE_ARRAY Then
			If EmbeddedTarget(ir) Then Return "&bmx_embedded_empty_array"
			Return "&bbEmptyArray"
		End If
		If value And value.kind = TEMPLATE_TYPE_NAMED Then
			If value.runtimeKind = TEMPLATE_RUNTIME_STRUCT And value.runtimeAbiName.length Then Return value.runtimeAbiName + "_New_ObjectNew()"
			If value.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return "0"
			Local referenced:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
			If referenced And referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then Return referenced.readableAbiName + "_New_ObjectNew()"
			If EmbeddedTarget(ir) Then Return "((" + CType(value, ir) + ")&bmx_embedded_null_object)"
			Return "((void *)&bbNullObject)"
		End If
		If value And value.kind = TEMPLATE_TYPE_BUILTIN Then
			If value.symbolName.ToLower() = "string" Then
				If EmbeddedTarget(ir) Then Return "&bmx_embedded_empty_string"
				Return "&bbEmptyString"
			End If
			If value.symbolName.ToLower() = "object" Then
				If EmbeddedTarget(ir) Then Return "((BMXEmbeddedObject *)&bmx_embedded_null_object)"
				Return "((BBOBJECT)&bbNullObject)"
			End If
		End If
		Return "0"
	End Function

	Function EmbeddedGenericArrayElementKind:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If StringTemplateType(value) Then Return "BMX_EMBEDDED_ARRAY_ELEMENT_STRING"
		If ManagedReferenceType(value, ir) Then Return "BMX_EMBEDDED_ARRAY_ELEMENT_OBJECT"
		Return "BMX_EMBEDDED_ARRAY_ELEMENT_VALUE"
	End Function

	Function StringTemplateType:Int(value:TTemplateTypeReference)
		Return value And value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = "string"
	End Function

	Function EmbeddedStringRuntimeFunctionName:String(abiName:String)
		Select abiName
			Case "bbStringCompare"; Return "bmx_embedded_string_compare"
			Case "bbStringEquals"; Return "bmx_embedded_string_equals"
			Case "bbStringHash"; Return "bmx_embedded_string_hash"
			Case "bbStringCompareCase"; Return "bmx_embedded_string_compare_case"
			Case "bbStringEqualsCase"; Return "bmx_embedded_string_equals_case"
			Case "bbStringHashCase"; Return "bmx_embedded_string_hash_case"
			Case "bbStringToString"; Return "bmx_embedded_string_to_string"
			Case "bbStringFind"; Return "bmx_embedded_string_find"
			Case "bbStringFindLast"; Return "bmx_embedded_string_find_last"
			Case "bbStringTrim"; Return "bmx_embedded_string_trim"
			Case "bbStringReplace"; Return "bmx_embedded_string_replace"
			Case "bbStringToLower"; Return "bmx_embedded_string_to_lower"
			Case "bbStringToUpper"; Return "bmx_embedded_string_to_upper"
			Case "bbStringStartsWith"; Return "bmx_embedded_string_starts_with"
			Case "bbStringEndsWith"; Return "bmx_embedded_string_ends_with"
			Case "bbStringContains"; Return "bmx_embedded_string_contains"
			Case "bbStringReplicate"; Return "bmx_embedded_string_replicate"
			Case "bbStringSplit"; Return "bmx_embedded_string_split"
			Case "bbStringJoin"; Return "bmx_embedded_string_join"
			Case "bbStringSplitInts"; Return "bmx_embedded_string_split_ints"
			Case "bbStringSplitBytes"; Return "bmx_embedded_string_split_bytes"
			Case "bbStringSplitShorts"; Return "bmx_embedded_string_split_shorts"
			Case "bbStringSplitUInts"; Return "bmx_embedded_string_split_uints"
			Case "bbStringSplitLongs"; Return "bmx_embedded_string_split_longs"
			Case "bbStringSplitULongs"; Return "bmx_embedded_string_split_ulongs"
			Case "bbStringSplitSizets"; Return "bmx_embedded_string_split_sizes"
			Case "bbStringSplitLongInts"; Return "bmx_embedded_string_split_long_ints"
			Case "bbStringSplitULongInts"; Return "bmx_embedded_string_split_ulong_ints"
			Case "bbStringSplitFloats"; Return "bmx_embedded_string_split_floats"
			Case "bbStringSplitDoubles"; Return "bmx_embedded_string_split_doubles"
			Case "bbStringJoinInts"; Return "bmx_embedded_string_join_ints"
			Case "bbStringJoinBytes"; Return "bmx_embedded_string_join_bytes"
			Case "bbStringJoinShorts"; Return "bmx_embedded_string_join_shorts"
			Case "bbStringJoinUInts"; Return "bmx_embedded_string_join_uints"
			Case "bbStringJoinLongs"; Return "bmx_embedded_string_join_longs"
			Case "bbStringJoinULongs"; Return "bmx_embedded_string_join_ulongs"
			Case "bbStringJoinSizets"; Return "bmx_embedded_string_join_sizes"
			Case "bbStringJoinLongInts"; Return "bmx_embedded_string_join_long_ints"
			Case "bbStringJoinULongInts"; Return "bmx_embedded_string_join_ulong_ints"
			Case "bbStringJoinFloats"; Return "bmx_embedded_string_join_floats"
			Case "bbStringJoinDoubles"; Return "bmx_embedded_string_join_doubles"
			Case "bbStringFromBytes"; Return "bmx_embedded_string_from_bytes"
			Case "bbStringFromShorts"; Return "bmx_embedded_string_from_shorts"
			Case "bbStringFromCString"; Return "bmx_embedded_string_from_c_string"
			Case "bbStringFromWString"; Return "bmx_embedded_string_from_w_string"
			Case "bbStringFromUTF8String"; Return "bmx_embedded_string_from_utf8_string"
			Case "bbStringFromUTF8Bytes"; Return "bmx_embedded_string_from_utf8_bytes"
			Case "bbStringToCString"; Return "bmx_embedded_string_to_c_string"
			Case "bbStringToWString"; Return "bmx_embedded_string_to_w_string"
			Case "bbStringToWStringBuffer"; Return "bmx_embedded_string_to_w_string_buffer"
			Case "bbStringToUTF8String"; Return "bmx_embedded_string_to_utf8_string"
			Case "bbStringToUTF8StringLen"; Return "bmx_embedded_string_to_utf8_string_len"
			Case "bbStringToUTF8StringBuffer"; Return "bmx_embedded_string_to_utf8_string_buffer"
			Case "bbStringToUTF32String"; Return "bmx_embedded_string_to_utf32_string"
			Case "bbStringFromUTF32String"; Return "bmx_embedded_string_from_utf32_string"
			Case "bbStringFromUTF32Bytes"; Return "bmx_embedded_string_from_utf32_bytes"
			Case "bbStringFromBytesAsHex"; Return "bmx_embedded_string_from_bytes_as_hex"
			Case "bbStringToBytesFromHex"; Return "bmx_embedded_string_to_bytes_from_hex"
			Case "bbStringToBytesFromHexEx"; Return "bmx_embedded_string_to_bytes_from_hex_ex"
			Case "bbStringFromInt"; Return "bmx_embedded_string_from_int32"
			Case "bbStringFromUInt"; Return "bmx_embedded_string_from_uint32"
			Case "bbStringFromLong"; Return "bmx_embedded_string_from_int64"
			Case "bbStringFromULong"; Return "bmx_embedded_string_from_uint64"
			Case "bbStringFromSizet"; Return "bmx_embedded_string_from_size"
			Case "bbStringFromLongInt"; Return "bmx_embedded_string_from_long"
			Case "bbStringFromULongInt"; Return "bmx_embedded_string_from_ulong"
			Case "bbStringFromFloat"; Return "bmx_embedded_string_from_float"
			Case "bbStringFromDouble"; Return "bmx_embedded_string_from_double"
			Case "bbStringToInt"; Return "bmx_embedded_string_to_int32"
			Case "bbStringToUInt"; Return "bmx_embedded_string_to_uint32"
			Case "bbStringToLong"; Return "bmx_embedded_string_to_int64"
			Case "bbStringToULong"; Return "bmx_embedded_string_to_uint64"
			Case "bbStringToSizet"; Return "bmx_embedded_string_to_size"
			Case "bbStringToLongInt"; Return "bmx_embedded_string_to_long"
			Case "bbStringToULongInt"; Return "bmx_embedded_string_to_ulong"
			Case "bbStringToFloat"; Return "bmx_embedded_string_to_float"
			Case "bbStringToDouble"; Return "bmx_embedded_string_to_double"
		End Select
		Return ""
	End Function

	Function EmbeddedBuiltinRuntimeFunctionName:String(abiName:String, receiverType:TTemplateTypeReference)
		If StringTemplateType(receiverType) Then Return EmbeddedStringRuntimeFunctionName(abiName)
		' The compact embedded Array ABI currently exposes allocation and element
		' operations, but not the desktop Array.Sort/Dimensions runtime helpers.
		Return ""
	End Function

	Function StringConcatOperandSupported:Int(value:TTemplateTypeReference)
		Return StringTemplateType(value) Or TGenericSpecializationSupport.ScalarNumericType(value)
	End Function

	Function NumericToString:String(expression:String, value:TTemplateTypeReference, diagnostics:TCompilerDiagnostic[] Var, ir:TCompilerGenericSpecializationIr = Null)
		If Not value Or value.kind <> TEMPLATE_TYPE_BUILTIN Then Return "&bbEmptyString"
		If EmbeddedTarget(ir) Then
			Select value.symbolName.ToLower()
				Case "byte", "short", "int" Return "bmx_embedded_string_from_int32(" + expression + ")"
				Case "uint" Return "bmx_embedded_string_from_uint32(" + expression + ")"
				Case "long" Return "bmx_embedded_string_from_int64(" + expression + ")"
				Case "ulong" Return "bmx_embedded_string_from_uint64(" + expression + ")"
				Case "size_t" Return "bmx_embedded_string_from_size(" + expression + ")"
				Case "longint" Return "bmx_embedded_string_from_long(" + expression + ")"
				Case "ulongint" Return "bmx_embedded_string_from_ulong(" + expression + ")"
				Case "float" Return "bmx_embedded_string_from_float(" + expression + ", 0)"
				Case "double" Return "bmx_embedded_string_from_double(" + expression + ", 0)"
			End Select
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3047", TBccMessages.GenericNumericStringConversionEmbeddedRuntimeMapping(value.CanonicalName()))]
			Return "&bmx_embedded_empty_string"
		End If
		Select value.symbolName.ToLower()
			Case "byte", "short", "int" Return "bbStringFromInt(" + expression + ")"
			Case "uint" Return "bbStringFromUInt(" + expression + ")"
			Case "long" Return "bbStringFromLong(" + expression + ")"
			Case "ulong" Return "bbStringFromULong(" + expression + ")"
			Case "size_t" Return "bbStringFromSizet(" + expression + ")"
			Case "longint" Return "bbStringFromLongInt(" + expression + ")"
			Case "ulongint" Return "bbStringFromULongInt(" + expression + ")"
			Case "float" Return "bbStringFromFloat(" + expression + ", 0)"
			Case "double" Return "bbStringFromDouble(" + expression + ", 0)"
		End Select
		diagnostics :+ [TCompilerDiagnostic.Create("BMXC3047", TBccMessages.GenericNumericStringConversionRuntimeMapping(value.CanonicalName()))]
		Return "&bbEmptyString"
	End Function

	Function EmitStringCodeUnits:String(encoded:String, ir:TCompilerGenericSpecializationIr = Null)
		If Not encoded.length Then
			If EmbeddedTarget(ir) Then Return "&bmx_embedded_empty_string"
			Return "&bbEmptyString"
		End If
		Local units:String[] = encoded.Split(",")
		Local result:String
		If EmbeddedTarget(ir) Then result = "bmx_embedded_string_from_shorts((const uint16_t[]){" Else result = "bbStringFromShorts((const unsigned short[]){"
		For Local index:Int = 0 Until units.length
			If index Then result :+ ", "
			result :+ units[index]
		Next
		Return result + "}, " + units.length + ")"
	End Function
End Type
