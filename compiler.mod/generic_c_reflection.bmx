' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"
Import "generic_c_types.bmx"
Import "generic_c_declarations.bmx"
Import "generic_c_debug.bmx"
Import "generic_c_expressions.bmx"
Import "generic_c_statements.bmx"

Type TGenericCReflection
	Function EmitEmbeddedGenericStructDescriptor:String(ir:TCompilerGenericSpecializationIr)
		Local descriptorName:String = TGenericCDebug.EmbeddedGenericStructDescriptorName(ir)
		Local fieldCount:Int
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			If TGenericCTypes.ManagedReferenceType(genericField.semanticType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(genericField.semanticType, ir) Then fieldCount :+ 1
		Next
		Local result:String
		If fieldCount Then result = "static const BMXEmbeddedValueField " + descriptorName + "_fields[" + fieldCount + "] = {~n"
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			If Not TGenericCTypes.ManagedReferenceType(genericField.semanticType, ir) And Not TGenericCTypes.EmbeddedGenericStructValueType(genericField.semanticType, ir) Then Continue
			Local kind:String = "BMX_EMBEDDED_VALUE_OBJECT"
			Local nestedDescriptor:String = "0"
			If genericField.semanticType.kind = TEMPLATE_TYPE_ARRAY Then kind = "BMX_EMBEDDED_VALUE_ARRAY"
			If TGenericCTypes.StringTemplateType(genericField.semanticType) Then kind = "BMX_EMBEDDED_VALUE_STRING"
			If TGenericCTypes.EmbeddedGenericStructValueType(genericField.semanticType, ir) Then
				kind = "BMX_EMBEDDED_VALUE_STRUCT"
				nestedDescriptor = TGenericCDebug.EmbeddedGenericValueDescriptor(genericField.semanticType, ir)
			End If
			result :+ "    { (uint32_t)offsetof(struct " + ir.specialization.readableAbiName + ", " + genericField.abiName + "), 0, 1, " + kind + ", " + nestedDescriptor + " },~n"
		Next
		Local fieldPointer:String = "0"
		If fieldCount Then
			result :+ "};~n"
			fieldPointer = descriptorName + "_fields"
		End If
		result :+ "const BMXEmbeddedValueDescriptor " + descriptorName + " = { " + TGenericCTypes.CQuoted(TGenericCTypes.SpecializationDisplayName(ir.specialization)) + ", (uint32_t)sizeof(struct " + ir.specialization.readableAbiName + "), " + fieldPointer + ", " + fieldCount + " };~n~n"
		Return result
	End Function

	Function EmitTypeReflectionSupport:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Or Not ir.specialization Then Return ""
		Local abiName:String = ir.specialization.readableAbiName
		Local result:String
		Local declarationCount:Int = 1
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If staticField.declaringSpecialization = ir.specialization And TemplateDebugTypeTag(staticField.semanticType, ir).length Then declarationCount :+ 1
		Next
		For Local fieldIndex:Int = 0 Until ir.declaredFieldCount
			Local irField:TCompilerGenericFieldIr = ir.fields[ir.declaredFieldStart + fieldIndex]
			If TemplateDebugTypeTag(irField.semanticType, ir).length Then declarationCount :+ 1
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			If ReflectionCallableSupported(constructor.parameters, Null, ir) Then result :+ EmitTypeConstructorReflectionWrapper(ir, constructor)
			declarationCount :+ 1
		Next
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If irMethod.declaringSpecialization <> ir.specialization Then Continue
			If ReflectionCallableSupported(irMethod.parameters, irMethod.returnType, ir) Then result :+ EmitTypeMethodReflectionWrapper(ir, irMethod)
			declarationCount :+ 1
		Next
		Local debugName:String = TGenericCTypes.SpecializationDisplayName(ir.specialization)
		Local typeFlags:String
		If ir.specialization.artifact.visibility = VISIBILITY_PRIVATE Then typeFlags :+ "P"
		If ir.specialization.artifact.visibility = VISIBILITY_PROTECTED Then typeFlags :+ "Q"
		If ir.specialization.artifact.isAbstract Then typeFlags :+ "A"
		If typeFlags.length Then debugName :+ "'" + typeFlags
		debugName = AppendTemplateMetadata(debugName, ir.specialization.artifact.metadata)
		Local debugScopeName:String = abiName + "_debug_scope"
		result :+ "static struct { unsigned int kind; const char *name; BBDebugDecl decls[" + declarationCount + "]; } " + debugScopeName + " = {~n"
		result :+ "    BBDEBUGSCOPE_USERTYPE, " + TGenericCTypes.CQuoted(debugName) + ", {~n"
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If staticField.declaringSpecialization <> ir.specialization Then Continue
			Local staticTag:String = TemplateDebugTypeTag(staticField.semanticType, ir)
			If Not staticTag.length Then Continue
			Local address:String = "(void *)&" + staticField.abiName
			If staticField.isThreadedGlobal Then address = "0"
			result :+ "        { BBDEBUGDECL_GLOBAL, " + TGenericCTypes.CQuoted(staticField.name) + ", " + TGenericCTypes.CQuoted(ReflectedTemplateMemberType(staticTag, staticField.visibility, staticField.metadata)) + ", .var_address = " + address + ", .reflection_wrapper = 0 },~n"
		Next
		For Local fieldIndex:Int = 0 Until ir.declaredFieldCount
			Local irField:TCompilerGenericFieldIr = ir.fields[ir.declaredFieldStart + fieldIndex]
			Local fieldTag:String = TemplateDebugTypeTag(irField.semanticType, ir)
			If Not fieldTag.length Then Continue
			result :+ "        { BBDEBUGDECL_FIELD, " + TGenericCTypes.CQuoted(irField.name) + ", " + TGenericCTypes.CQuoted(ReflectedTemplateMemberType(fieldTag, irField.visibility, irField.metadata, irField.isReadOnly)) + ", .field_offset = offsetof(struct " + abiName + "_obj, " + irField.abiName + "), .reflection_wrapper = 0 },~n"
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			Local wrapperName:String = "0"
			If ReflectionCallableSupported(constructor.parameters, Null, ir) Then wrapperName = TypeConstructorReflectionWrapperName(constructor)
			result :+ "        { BBDEBUGDECL_TYPEMETHOD, " + TGenericCTypes.CQuoted("New") + ", " + TGenericCTypes.CQuoted(ReflectedTemplateMemberType(ReflectedTemplateRoutineType(constructor.parameters, Null, ir), constructor.visibility, constructor.metadata)) + ", .func_ptr = (BBFuncPtr)&" + constructor.abiName + "_init, .reflection_wrapper = " + wrapperName + " },~n"
		Next
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If irMethod.declaringSpecialization <> ir.specialization Then Continue
			Local wrapperName:String = "0"
			If ReflectionCallableSupported(irMethod.parameters, irMethod.returnType, ir) Then wrapperName = TypeMethodReflectionWrapperName(irMethod)
			Local declarationKind:String = "BBDEBUGDECL_TYPEMETHOD"
			If irMethod.isTypeFunction Then declarationKind = "BBDEBUGDECL_TYPEFUNCTION"
			result :+ "        { " + declarationKind + ", " + TGenericCTypes.CQuoted(irMethod.name) + ", " + TGenericCTypes.CQuoted(ReflectedTemplateMemberType(ReflectedTemplateRoutineType(irMethod.parameters, irMethod.returnType, ir), irMethod.visibility, irMethod.metadata)) + ", .func_ptr = (BBFuncPtr)&" + irMethod.abiName + ", .reflection_wrapper = " + wrapperName + " },~n"
		Next
		result :+ "        { BBDEBUGDECL_END, 0, 0, .var_address = 0, .reflection_wrapper = 0 }~n"
		result :+ "    }~n};~n~n"
		Return result
	End Function

	Function EmitTypeMethodReflectionWrapper:String(ir:TCompilerGenericSpecializationIr, irMethod:TCompilerGenericMethodIr)
		Local result:String = "static void " + TypeMethodReflectionWrapperName(irMethod) + "(void **buf) {~n"
		Local offset:String
		Local call:String
		If TGenericCTypes.VoidType(irMethod.returnType) Then
			call = "    " + irMethod.abiName + "("
		Else
			Local returnType:String = TGenericCTypes.CValueDeclaration(irMethod.returnType, "", ir)
			Local returnStorageType:String = TGenericCTypes.CValueDeclaration(irMethod.returnType, "*", ir)
			call = "    *((" + returnStorageType + ")buf) = " + irMethod.abiName + "("
			offset = ReflectionBufferSlotCount(returnType)
		End If
		If Not irMethod.isTypeFunction Then
			Local receiverType:String = "struct " + ir.specialization.readableAbiName + "_obj *"
			call :+ ReflectionBufferValue(receiverType, offset)
			If offset.length Then offset :+ " + "
			offset :+ ReflectionBufferSlotCount(receiverType)
		End If
		For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
			If Not irMethod.isTypeFunction Or parameter <> irMethod.parameters[0] Then call :+ ", "
			call :+ ReflectionBufferParameterValue(parameter, ir, offset)
			If offset.length Then offset :+ " + "
			offset :+ ReflectionBufferSlotCount(ReflectionParameterCType(parameter, ir))
		Next
		Return result + call + ");~n}~n"
	End Function

	Function EmitTypeConstructorReflectionWrapper:String(ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr)
		Local receiverType:String = "struct " + ir.specialization.readableAbiName + "_obj *"
		Local result:String = "static void " + TypeConstructorReflectionWrapperName(constructor) + "(void **buf) {~n"
		result :+ "    " + constructor.abiName + "_init(" + ReflectionBufferValue(receiverType, "")
		Local offset:String = ReflectionBufferSlotCount(receiverType)
		For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
			result :+ ", " + ReflectionBufferParameterValue(parameter, ir, offset)
			If offset.length Then offset :+ " + "
			offset :+ ReflectionBufferSlotCount(ReflectionParameterCType(parameter, ir))
		Next
		Return result + ");~n}~n"
	End Function

	Function TypeMethodReflectionWrapperName:String(irMethod:TCompilerGenericMethodIr)
		Return irMethod.abiName + "_ReflectionWrapper"
	End Function

	Function TypeConstructorReflectionWrapperName:String(constructor:TCompilerGenericMethodIr)
		Return constructor.abiName + "_init_ReflectionWrapper"
	End Function

	Function EmitStructReflectionSupport:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Or Not ir.specialization Then Return ""
		Local abiName:String = ir.specialization.readableAbiName
		Local result:String
		Local declarationCount:Int = 1
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If TemplateDebugTypeTag(staticField.semanticType, ir).length Then declarationCount :+ 1
		Next
		For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
			If TemplateDebugTypeTag(irField.semanticType, ir).length Then declarationCount :+ 1
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			If ReflectionCallableSupported(constructor.parameters, Null, ir) Then result :+ EmitStructConstructorReflectionWrapper(ir, constructor)
			declarationCount :+ 1
		Next
		If Not ir.constructors.length Then
			result :+ EmitStructConstructorReflectionWrapper(ir, Null)
			declarationCount :+ 1
		End If
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If ReflectionCallableSupported(irMethod.parameters, irMethod.returnType, ir) Then result :+ EmitStructMethodReflectionWrapper(ir, irMethod)
			declarationCount :+ 1
		Next
		Local debugScopeName:String = abiName + "_debug_scope"
		Local debugName:String = ReflectedTemplateMemberType(TGenericCTypes.SpecializationDisplayName(ir.specialization), ir.specialization.artifact.visibility, ir.specialization.artifact.metadata)
		result :+ "static struct { unsigned int kind; const char *name; BBDebugDecl decls[" + declarationCount + "]; } " + debugScopeName + " = {~n"
		result :+ "    BBDEBUGSCOPE_USERSTRUCT, " + TGenericCTypes.CQuoted(debugName) + ", {~n"
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			Local staticTag:String = TemplateDebugTypeTag(staticField.semanticType, ir)
			If Not staticTag.length Then Continue
			Local address:String = "(void *)&" + staticField.abiName
			If staticField.isThreadedGlobal Then address = "0"
			result :+ "        { BBDEBUGDECL_GLOBAL, " + TGenericCTypes.CQuoted(staticField.name) + ", " + TGenericCTypes.CQuoted(ReflectedTemplateMemberType(staticTag, staticField.visibility, staticField.metadata)) + ", .var_address = " + address + ", .reflection_wrapper = 0 },~n"
		Next
		For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
			Local fieldTag:String = TemplateDebugTypeTag(irField.semanticType, ir)
			If Not fieldTag.length Then Continue
			result :+ "        { BBDEBUGDECL_FIELD, " + TGenericCTypes.CQuoted(irField.name) + ", " + TGenericCTypes.CQuoted(ReflectedTemplateMemberType(fieldTag, irField.visibility, irField.metadata, irField.isReadOnly)) + ", .field_offset = offsetof(struct " + abiName + ", " + irField.abiName + "), .reflection_wrapper = 0 },~n"
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			Local constructorWrapperName:String = "0"
			If ReflectionCallableSupported(constructor.parameters, Null, ir) Then constructorWrapperName = StructConstructorReflectionWrapperName(ir, constructor)
			result :+ "        { BBDEBUGDECL_TYPEMETHOD, ~qNew~q, " + TGenericCTypes.CQuoted(ReflectedTemplateMemberType(ReflectedTemplateRoutineType(constructor.parameters, Null, ir), constructor.visibility, constructor.metadata)) + ", .func_ptr = (BBFuncPtr)&" + constructor.abiName + ", .reflection_wrapper = " + constructorWrapperName + " },~n"
		Next
		If Not ir.constructors.length Then
			result :+ "        { BBDEBUGDECL_TYPEMETHOD, ~qNew~q, ~q()~q, .func_ptr = (BBFuncPtr)&" + abiName + "_New, .reflection_wrapper = " + StructConstructorReflectionWrapperName(ir, Null) + " },~n"
		End If
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			Local methodWrapperName:String = "0"
			If ReflectionCallableSupported(irMethod.parameters, irMethod.returnType, ir) Then methodWrapperName = StructMethodReflectionWrapperName(irMethod)
			Local declarationKind:String = "BBDEBUGDECL_TYPEMETHOD"
			If irMethod.isStatic Then declarationKind = "BBDEBUGDECL_TYPEFUNCTION"
			result :+ "        { " + declarationKind + ", " + TGenericCTypes.CQuoted(irMethod.name) + ", " + TGenericCTypes.CQuoted(ReflectedTemplateMemberType(ReflectedTemplateRoutineType(irMethod.parameters, irMethod.returnType, ir), irMethod.visibility, irMethod.metadata)) + ", .func_ptr = (BBFuncPtr)&" + irMethod.abiName + ", .reflection_wrapper = " + methodWrapperName + " },~n"
		Next
		result :+ "        { BBDEBUGDECL_END, 0, 0, .struct_size = sizeof(struct " + abiName + "), .reflection_wrapper = 0 }~n"
		result :+ "    }~n};~n~n"
		result :+ EmitThreadedStaticInitialization(ir, diagnostics, debugScopeName)
		result :+ "void " + abiName + "_register(void) {~n"
		result :+ "    static int registered = 0;~n"
		result :+ "    if (!registered) {~n"
		result :+ "        registered = 1;~n"
		Local registrationIndent:String = "        "
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then
			result :+ "        BBOBJECT bmx_initialization_exception = (BBOBJECT)&bbNullObject;~n"
			result :+ "        bbExTry {~n"
			result :+ "        case 0: {~n"
			If ir.specialization.debugInstrumentation Then result :+ "            bbOnDebugPushExState();~n"
			result :+ "            " + ThreadInitializationFlagName(ir) + " = 1;~n"
			registrationIndent = "            "
		End If
		result :+ EmitReferencedTypeRegistrations(ir, registrationIndent)
		result :+ EmitStaticFieldInitializers(ir, diagnostics, registrationIndent)
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result :+ registrationIndent + ThreadInitializationFlagName(ir) + " = 2;~n"
		Local reflectionDeclarationIndex:Int
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If Not TemplateDebugTypeTag(staticField.semanticType, ir).length Then Continue
			If staticField.isThreadedGlobal Then result :+ registrationIndent + debugScopeName + ".decls[" + reflectionDeclarationIndex + "].var_address = (void *)&" + staticField.abiName + ";~n"
			reflectionDeclarationIndex :+ 1
		Next
		result :+ registrationIndent + "bbObjectRegisterStruct((BBDebugScope *)&" + debugScopeName + ");~n"
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then
			result :+ "            bbExLeave();~n"
			If ir.specialization.debugInstrumentation Then result :+ "            bbOnDebugPopExState();~n"
			result :+ "        } break;~n"
			result :+ "        case 1: {~n"
			If ir.specialization.debugInstrumentation Then result :+ "            bbOnDebugPopExState();~n"
			result :+ "            bmx_initialization_exception = bbExCatch();~n"
			result :+ "            registered = 0;~n"
			result :+ "            " + ThreadInitializationFlagName(ir) + " = 0;~n"
			result :+ "            bbExThrow((BBObject *)bmx_initialization_exception);~n"
			result :+ "        } break;~n"
			result :+ "        }~n"
		End If
		result :+ "    }~n"
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result :+ "    " + TGenericCDeclarations.ThreadInitializationName(ir) + "();~n"
		result :+ "}~n"
		Return result
	End Function

	Function EmitStructMethodReflectionWrapper:String(ir:TCompilerGenericSpecializationIr, irMethod:TCompilerGenericMethodIr)
		Local wrapperName:String = StructMethodReflectionWrapperName(irMethod)
		Local result:String = "static void " + wrapperName + "(void **buf) {~n"
		Local offset:String
		Local call:String
		If TGenericCTypes.VoidType(irMethod.returnType) Then
			call = "    " + irMethod.abiName + "("
		Else
			Local returnType:String = TGenericCTypes.CValueDeclaration(irMethod.returnType, "", ir)
			Local returnStorageType:String = TGenericCTypes.CValueDeclaration(irMethod.returnType, "*", ir)
			call = "    *((" + returnStorageType + ")buf) = " + irMethod.abiName + "("
			offset = ReflectionBufferSlotCount(returnType)
		End If
		If Not irMethod.isStatic Then
			Local receiverType:String = "struct " + ir.specialization.readableAbiName + " *"
			call :+ ReflectionBufferValue(receiverType, offset)
			If offset.length Then offset :+ " + "
			offset :+ ReflectionBufferSlotCount(receiverType)
		End If
		For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
			If Not irMethod.isStatic Or parameter <> irMethod.parameters[0] Then call :+ ", "
			call :+ ReflectionBufferParameterValue(parameter, ir, offset)
			If offset.length Then offset :+ " + "
			offset :+ ReflectionBufferSlotCount(ReflectionParameterCType(parameter, ir))
		Next
		Return result + call + ");~n}~n"
	End Function

	Function EmitStructConstructorReflectionWrapper:String(ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr)
		Local abiName:String = ir.specialization.readableAbiName
		Local helperName:String = abiName + "_New"
		If constructor Then helperName = constructor.abiName
		Local result:String = "static void " + StructConstructorReflectionWrapperName(ir, constructor) + "(void **buf) {~n"
		Local receiverType:String = "struct " + abiName + " *"
		' Reflection supplies the address of the boxed Struct value in the
		' first pointer-sized slot. The canonical constructor helper returns
		' the new value by value, so assign through that supplied address.
		result :+ "    *" + ReflectionBufferValue(receiverType, "") + " = " + helperName + "("
		Local offset:String = ReflectionBufferSlotCount(receiverType)
		If constructor Then
			For Local index:Int = 0 Until constructor.parameters.length
				If index Then result :+ ", "
				Local parameter:TGenericTemplateValueParameter = constructor.parameters[index]
				Local parameterType:String = ReflectionParameterCType(parameter, ir)
				result :+ ReflectionBufferParameterValue(parameter, ir, offset)
				If offset.length Then offset :+ " + "
				offset :+ ReflectionBufferSlotCount(parameterType)
			Next
		End If
		Return result + ");~n}~n"
	End Function

	Function ReflectionBufferValue:String(cType:String, offset:String)
		Local address:String = "buf"
		If offset.length Then address = "(buf + (" + offset + "))"
		Return "*((" + cType + " *)" + address + ")"
	End Function

	Function ReflectionBufferSlotCount:String(cType:String)
		Return "((sizeof(" + cType + ") + sizeof(void *) - 1) / sizeof(void *))"
	End Function

	Function ReflectionParameterCType:String(parameter:TGenericTemplateValueParameter, ir:TCompilerGenericSpecializationIr)
		Local result:String = TGenericCTypes.CType(parameter.semanticType, ir)
		If parameter.passingMode = PARAMETER_PASS_VAR Then result :+ " *"
		Return result
	End Function

	Function ReflectionBufferParameterValue:String(parameter:TGenericTemplateValueParameter, ir:TCompilerGenericSpecializationIr, offset:String)
		If Not parameter.semanticType Or parameter.semanticType.kind <> TEMPLATE_TYPE_CALLABLE Then
			Return ReflectionBufferValue(ReflectionParameterCType(parameter, ir), offset)
		End If
		' A supported value-mode callable occupies one pointer-sized buffer slot.
		' Cast that slot's address to a pointer to the exact closed function-pointer
		' type before dereferencing it; BBFuncPtr would discard the prototype.
		Local storageType:String = TGenericCTypes.CValueDeclaration(parameter.semanticType, "*", ir)
		Local address:String = "buf"
		If offset.length Then address = "(buf + (" + offset + "))"
		Return "*((" + storageType + ")" + address + ")"
	End Function

	Function ReflectionCallableSupported:Int(parameters:TGenericTemplateValueParameter[], returnType:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If returnType And returnType.kind = TEMPLATE_TYPE_CALLABLE And Not TCompilerGenericSpecializationLowerer.SupportedCallableType(returnType, ir) Then Return False
		If returnType And Not TGenericCTypes.VoidType(returnType) And Not TemplateDebugTypeTag(returnType, ir).length Then Return False
		For Local parameter:TGenericTemplateValueParameter = EachIn parameters
			If parameter.semanticType And parameter.semanticType.kind = TEMPLATE_TYPE_CALLABLE Then
				If parameter.passingMode <> PARAMETER_PASS_VALUE Then Return False
				If Not TCompilerGenericSpecializationLowerer.SupportedCallableType(parameter.semanticType, ir) Then Return False
			End If
			If Not TemplateDebugTypeTag(parameter.semanticType, ir).length Then Return False
		Next
		Return True
	End Function

	Function StructMethodReflectionWrapperName:String(irMethod:TCompilerGenericMethodIr)
		Return irMethod.abiName + "_ReflectionWrapper"
	End Function

	Function StructConstructorReflectionWrapperName:String(ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr)
		If constructor Then Return constructor.abiName + "_ReflectionWrapper"
		Return ir.specialization.readableAbiName + "_New_ReflectionWrapper"
	End Function

	Function ReflectedTemplateRoutineType:String(parameters:TGenericTemplateValueParameter[], returnType:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		Local result:String = "("
		For Local index:Int = 0 Until parameters.length
			If index Then result :+ ","
			If parameters[index].passingMode = PARAMETER_PASS_VAR Then result :+ "&"
			result :+ TemplateDebugTypeTag(parameters[index].semanticType, ir)
		Next
		result :+ ")"
		If returnType And Not TGenericCTypes.VoidType(returnType) Then result :+ TemplateDebugTypeTag(returnType, ir)
		Return result
	End Function

	Function ReflectedTemplateMemberType:String(typeTag:String, visibility:Int, metadata:TGenericTemplateMetadataEntry[] = Null, isReadOnly:Int = False)
		Local modifiers:String
		If visibility = VISIBILITY_PRIVATE Then modifiers :+ "P"
		If visibility = VISIBILITY_PROTECTED Then modifiers :+ "Q"
		If isReadOnly Then modifiers :+ "R"
		If modifiers.length Then typeTag :+ "'" + modifiers
		Return AppendTemplateMetadata(typeTag, metadata)
	End Function

	Function AppendTemplateMetadata:String(typeTag:String, metadata:TGenericTemplateMetadataEntry[])
		If metadata.length Then
			typeTag :+ "{"
			For Local index:Int = 0 Until metadata.length
				If index Then typeTag :+ " "
				typeTag :+ metadata[index].key + "=~q" + metadata[index].value + "~q"
			Next
			typeTag :+ "}"
		End If
		Return typeTag
	End Function

	Function TemplateDebugTypeTag:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not value Then Return ""
		If value.kind = TEMPLATE_TYPE_POINTER Then
			Local elementTag:String = TemplateDebugTypeTag(value.elementType, ir)
			If Not elementTag.length Then Return ""
			Return "*" + elementTag
		End If
		If value.kind = TEMPLATE_TYPE_ARRAY Then
			Local elementTag:String = TemplateDebugTypeTag(value.elementType, ir)
			If Not elementTag.length Then Return ""
			Local rankTag:String = "["
			For Local index:Int = 1 Until value.rank
				rankTag :+ ","
			Next
			Return rankTag + "]" + elementTag
		End If
		If value.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
			Local elementTag:String = TemplateDebugTypeTag(value.elementType, ir)
			If Not elementTag.length Then Return ""
			Return "[" + value.staticArrayLength + "]" + elementTag
		End If
		If value.kind = TEMPLATE_TYPE_CALLABLE Then
			Local callableTag:String = "("
			For Local index:Int = 0 Until value.arguments.length
				If index Then callableTag :+ ","
				If index < value.callableParameterModes.length And value.callableParameterModes[index] = PARAMETER_PASS_VAR Then callableTag :+ "&"
				Local parameterTag:String = TemplateDebugTypeTag(value.arguments[index], ir)
				If Not parameterTag.length Then Return ""
				callableTag :+ parameterTag
			Next
			callableTag :+ ")"
			If value.elementType And Not TGenericCTypes.VoidType(value.elementType) Then
				Local returnTag:String = TemplateDebugTypeTag(value.elementType, ir)
				If Not returnTag.length Then Return ""
				callableTag :+ returnTag
			End If
			Return callableTag
		End If
		If value.kind = TEMPLATE_TYPE_CLOSURE Then
			Local closureTag:String = "!("
			For Local index:Int = 0 Until value.arguments.length
				If index Then closureTag :+ ","
				If index < value.callableParameterModes.length And value.callableParameterModes[index] = PARAMETER_PASS_VAR Then closureTag :+ "&"
				Local parameterTag:String = TemplateDebugTypeTag(value.arguments[index], ir)
				If Not parameterTag.length Then Return ""
				closureTag :+ parameterTag
			Next
			closureTag :+ ")"
			If value.elementType And Not TGenericCTypes.VoidType(value.elementType) Then
				Local returnTag:String = TemplateDebugTypeTag(value.elementType, ir)
				If Not returnTag.length Then Return ""
				closureTag :+ returnTag
			End If
			Return closureTag
		End If
		If value.kind = TEMPLATE_TYPE_NAMED Then
			Local referenced:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
			Local displayName:String = value.symbolName
			If referenced Then displayName = TGenericCTypes.SpecializationDisplayName(referenced)
			If referenced Then
				If referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then Return "@" + displayName
				Return ":" + displayName
			End If
			If value.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then Return "@" + displayName
			If value.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return "/" + displayName
			If value.runtimeKind = TEMPLATE_RUNTIME_CLASS Or value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Then Return ":" + displayName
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
		Return ""
	End Function

	Function FieldInitializerValue:String(irField:TCompilerGenericFieldIr, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not irField Or Not irField.initializer Then Return TGenericCTypes.DefaultValue(irField.semanticType, ir)
		Return TGenericCExpressions.EmitExpression(irField.initializer, ir, Null, diagnostics)
	End Function

	Function ThreadInitializationFlagName:String(ir:TCompilerGenericSpecializationIr)
		If Not ir Or Not ir.specialization Then Return ""
		Return ir.specialization.readableAbiName + "_thread_initialized"
	End Function

	Function EmitThreadedStaticInitialization:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, debugScopeName:String)
		If Not TGenericCDeclarations.HasThreadedStaticFields(ir) Then Return ""
		Local result:String
		If ir.baseSpecialization Then result :+ "void " + ir.baseSpecialization.readableAbiName + "_thread_init(void);~n"
		result :+ "void " + TGenericCDeclarations.ThreadInitializationName(ir) + "(void) {~n"
		If ir.baseSpecialization Then result :+ "    " + ir.baseSpecialization.readableAbiName + "_thread_init();~n"
		result :+ "    if (" + ThreadInitializationFlagName(ir) + " == 0) {~n"
		result :+ "        " + ThreadInitializationFlagName(ir) + " = 1;~n"
		result :+ "        BBOBJECT bmx_initialization_exception = (BBOBJECT)&bbNullObject;~n"
		result :+ "        bbExTry {~n"
		result :+ "        case 0: {~n"
		If ir.specialization.debugInstrumentation Then result :+ "            bbOnDebugPushExState();~n"
		result :+ EmitStaticFieldInitializers(ir, diagnostics, "            ", True)
		result :+ "            " + ThreadInitializationFlagName(ir) + " = 2;~n"
		result :+ "            bbExLeave();~n"
		If ir.specialization.debugInstrumentation Then result :+ "            bbOnDebugPopExState();~n"
		result :+ "        } break;~n"
		result :+ "        case 1: {~n"
		If ir.specialization.debugInstrumentation Then result :+ "            bbOnDebugPopExState();~n"
		result :+ "            bmx_initialization_exception = bbExCatch();~n"
		result :+ "            " + ThreadInitializationFlagName(ir) + " = 0;~n"
		result :+ "            bbExThrow((BBObject *)bmx_initialization_exception);~n"
		result :+ "        } break;~n"
		result :+ "        }~n"
		result :+ "    }~n"
		Local reflectionDeclarationIndex:Int
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If staticField.declaringSpecialization <> ir.specialization Or Not TemplateDebugTypeTag(staticField.semanticType, ir).length Then Continue
			If staticField.isThreadedGlobal Then result :+ "    " + debugScopeName + ".decls[" + reflectionDeclarationIndex + "].var_address = (void *)&" + staticField.abiName + ";~n"
			reflectionDeclarationIndex :+ 1
		Next
		result :+ "}~n~n"
		Return result
	End Function

	Function EmitReferencedTypeRegistrations:String(ir:TCompilerGenericSpecializationIr, indent:String)
		If Not ir Or Not ir.specialization Then Return ""
		Local result:String
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If Not referenced Or referenced = ir.specialization Or referenced.IsAbiReferenceOnly() Then Continue
			If Not referenced.artifact Or Not referenced.artifact.identity Or referenced.artifact.identity.declarationKind = GENERIC_DECLARATION_ROUTINE Then Continue
			result :+ indent + referenced.readableAbiName + "_register();~n"
		Next
		Return result
	End Function

	Function EmitStaticFieldInitializers:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, indent:String, threadedOnly:Int = False)
		If Not ir Then Return ""
		Local result:String
		Local temporaries:TMap = New TMap
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If staticField.declaringSpecialization And staticField.declaringSpecialization <> ir.specialization Then Continue
			If threadedOnly And Not staticField.isThreadedGlobal Then Continue
			If staticField.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
				Local elementDefault:String = TGenericCTypes.DefaultValue(staticField.semanticType.elementType, ir)
				Local fieldStruct:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(staticField.semanticType.elementType, ir)
				If fieldStruct And fieldStruct.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then
					elementDefault = fieldStruct.readableAbiName + "_New_ObjectNew()"
				Else If staticField.semanticType.elementType.runtimeKind = TEMPLATE_RUNTIME_STRUCT And staticField.semanticType.elementType.runtimeAbiName.length Then
					elementDefault = staticField.semanticType.elementType.runtimeAbiName + "_New_ObjectNew()"
				End If
				Local indexName:String = "bmx_static_" + TCompilerAbiNamer.Sanitize(staticField.name.ToLower()) + "_index"
				result :+ indent + "for (BBUINT " + indexName + " = 0; " + indexName + " < (BBUINT)" + staticField.semanticType.staticArrayLength + "; ++" + indexName + ") " + staticField.abiName + "[" + indexName + "] = " + elementDefault + ";~n"
			Else
				result :+ TGenericCStatements.EmitArrayLiteralTemporaryDeclarations(staticField.initializer, temporaries, ir, indent)
				result :+ indent + staticField.abiName + " = " + FieldInitializerValue(staticField, ir, diagnostics) + ";~n"
			End If
		Next
		Return result
	End Function
End Type
