' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"
Import "generic_c_types.bmx"
Import "generic_c_closures.bmx"
Import "generic_c_declarations.bmx"
Import "generic_c_iterators.bmx"
Import "generic_c_debug.bmx"
Import "generic_c_expressions.bmx"
Import "generic_c_statements.bmx"
Import "generic_c_reflection.bmx"
Import "generic_c_routines.bmx"

Type TCompilerGenericCUnitEmitter
	' Public emission entry points used by the planner and compiler clients.
	Function EmbeddedBaselineUnsupportedReason:String(ir:TCompilerGenericSpecializationIr)
		Return TGenericCDeclarations.EmbeddedBaselineUnsupportedReason(ir)
	End Function

	Function RuntimeTypeHeaderIncludes:String(value:TTemplateTypeReference, configuration:TCompilerGenericConfiguration, emitted:TMap)
		Return TGenericCDeclarations.RuntimeTypeHeaderIncludes(value, configuration, emitted)
	End Function

	Function RuntimeTypeHeaderIncludesForSpecialization:String(value:TTemplateTypeReference, specialization:TGenericSpecializationNode, emitted:TMap)
		Return TGenericCDeclarations.RuntimeTypeHeaderIncludesForSpecialization(value, specialization, emitted)
	End Function

	Function EmitDeclarations:String(ir:TCompilerGenericSpecializationIr, diagnostics:String[] Var, includeReferencedInterfaces:Int = True, includeReferencedStructs:Int = True, emittedClassLayouts:TMap = Null)
		Return TGenericCDeclarations.EmitDeclarations(ir, diagnostics, includeReferencedInterfaces, includeReferencedStructs, emittedClassLayouts)
	End Function

	Function EmitDeclarations:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, includeReferencedInterfaces:Int = True, includeReferencedStructs:Int = True, emittedClassLayouts:TMap = Null)
		Return TGenericCDeclarations.EmitDeclarations(ir, diagnostics, includeReferencedInterfaces, includeReferencedStructs, emittedClassLayouts)
	End Function

	Function DynamicImplementationRegistrationName:String(ir:TCompilerGenericSpecializationIr)
		Return TGenericSpecializationSupport.DynamicImplementationRegistrationName(ir)
	End Function

	Function TemplateDebugTypeTag:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		Return TGenericCReflection.TemplateDebugTypeTag(value, ir)
	End Function

	Function GenericCoverageRegistrationName:String(ir:TCompilerGenericSpecializationIr)
		Return TGenericCDebug.GenericCoverageRegistrationName(ir)
	End Function

	Function StructNullOperand:Int(node:TGenericTemplateNode)
		Return TGenericCTypes.StructNullOperand(node)
	End Function

	Function EmitImplementationUnit:String(ir:TCompilerGenericSpecializationIr, diagnostics:String[] Var, declarationText:String = "")
		Local structured:TCompilerDiagnostic[]
		Local result:String = EmitImplementationUnit(ir, structured, declarationText)
		For Local diagnostic:TCompilerDiagnostic = EachIn structured
			diagnostics :+ [diagnostic.code + " " + diagnostic.message]
		Next
		Return result
	End Function

	Function EmitImplementationUnit:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, declarationText:String = "")
		If Not ir Or Not ir.specialization Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3020", TBccMessages.GenericTypedGenericSpecializationIrRequiredImplementationEmission())]
			Return ""
		End If
		TGenericCDebug.ResetGenericCoverage(ir)
		If ir.isRoutine Then Return EmitRoutineImplementationUnit(ir, diagnostics, declarationText)
		If ir.isInterface Then Return EmitInterfaceImplementationUnit(ir, diagnostics, declarationText)
		If ir.isStruct Then Return EmitStructImplementationUnit(ir, diagnostics, declarationText)
		If TGenericCTypes.EmbeddedTarget(ir) Then Return EmitEmbeddedTypeImplementationUnit(ir, diagnostics, declarationText)
		Local abiName:String = ir.specialization.readableAbiName
		Local result:TStringBuilder = New TStringBuilder(8192)
		result.Append(TGenericCDeclarations.UnitPreamble(ir, True))
		Local directOrdinaryBase:Int = ir.ordinaryBase And Not ir.baseSpecialization
		Local ordinaryBaseDescriptor:String
		If ir.ordinaryBase Then
			Local baseAbi:String = ir.ordinaryBase.abiName
			result.Append("#include <string.h>~nextern struct BBClass_" + baseAbi + " " + baseAbi + ";~n")
			ordinaryBaseDescriptor = "((BBClass *)&" + baseAbi + ")"
		End If
		Local runtimeDeclarationText:String = TGenericCRoutines.EmitOrdinaryRuntimeTypeDeclarationsForMembers(ir, diagnostics)
		If runtimeDeclarationText.length Then result.Append(runtimeDeclarationText + "~n")
		If Not declarationText.length Then declarationText = TGenericCDeclarations.EmitDeclarations(ir, diagnostics)
		result.Append(declarationText + "~n")
		result.Append(EmitStaticFieldDefinitions(ir, diagnostics))
		result.Append(EmitGenericDataSupport(ir, diagnostics))
		result.Append("static void " + abiName + "_initialize_fields(struct " + abiName + "_obj *self) {~n")
		result.Append("    self->clas = &" + abiName + ";~n")
		For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
			If irField.ordinaryOwner.length Then Continue
			If irField.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
				Local fieldIndex:String = "bmx_" + TCompilerAbiNamer.Sanitize(irField.abiName) + "_index"
				Local elementDefault:String = TGenericCTypes.DefaultValue(irField.semanticType.elementType, ir)
				Local fieldStruct:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(irField.semanticType.elementType, ir)
				If fieldStruct And fieldStruct.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then elementDefault = fieldStruct.readableAbiName + "_New_ObjectNew()"
				result.Append("    for (BBUINT " + fieldIndex + " = 0; " + fieldIndex + " < (BBUINT)" + irField.semanticType.staticArrayLength + "; ++" + fieldIndex + ") self->" + irField.abiName + "[" + fieldIndex + "] = " + elementDefault + ";~n")
			Else
				result.Append("    self->" + irField.abiName + " = " + TGenericCReflection.FieldInitializerValue(irField, ir, diagnostics) + ";~n")
			End If
		Next
		result.Append("}~n~n")
		result.Append("static void " + abiName + "_ctor(struct " + abiName + "_obj *self) {~n")
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result.Append("    " + TGenericCDeclarations.ThreadInitializationName(ir) + "();~n")
		If ir.ordinaryBase Then result.Append("    " + ordinaryBaseDescriptor + "->ctor((BBOBJECT)self);~n")
		result.Append("    " + abiName + "_initialize_fields(self);~n}~n~n")
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If irMethod.ordinaryOwner.length Then Continue
			If irMethod.declaringSpecialization And irMethod.declaringSpecialization <> ir.specialization Then Continue
			result.Append(TGenericCRoutines.EmitLocalRoutineSupport(irMethod, irMethod.body, ir, diagnostics))
			Local parameters:String
			If Not irMethod.isTypeFunction Then parameters = "struct " + abiName + "_obj *self"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				If parameters.length Then parameters :+ ", "
				parameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			If Not parameters.length Then parameters = "void"
			If TGenericCIterators.GenericNodeContainsYield(irMethod.body) Then
				result.Append(TGenericCRoutines.EmitGenericIteratorRoutineImplementation(ir, irMethod, parameters, diagnostics))
				Continue
			End If
			Local implementationName:String = irMethod.abiName
			If irMethod.isDestructor Then implementationName :+ "_body"
			result.Append(TGenericCStatements.EmitGenericGdbLineDirective(irMethod.source, ir, "") + TGenericCTypes.CFunctionDeclaration(irMethod.returnType, implementationName, parameters, ir) + " {~n")
			If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result.Append("    " + TGenericCDeclarations.ThreadInitializationName(ir) + "();~n")
			If Not irMethod.isTypeFunction Then result.Append("    (void)self;~n")
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				result.Append("    (void)" + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n")
			Next
			If irMethod.isDeferredStub Then
				result.Append("    brl_blitz_RuntimeError(bbStringFromCString(" + TGenericCTypes.CQuoted("Compiler reached an unplanned polymorphic-recursive generic method body: " + TGenericCTypes.SpecializationDisplayName(ir.specialization) + "." + irMethod.name) + "));~n")
				If TGenericCTypes.VoidType(irMethod.returnType) Then result.Append("    return;~n") Else result.Append("    return " + TGenericCTypes.DefaultValue(irMethod.returnType, ir) + ";~n")
			Else
				result.Append(TGenericCStatements.EmitBody(irMethod.body, ir, irMethod, diagnostics))
			End If
			result.Append("}~n~n")
			If irMethod.isDestructor Then
				result.Append(TGenericCTypes.CFunctionDeclaration(irMethod.returnType, irMethod.abiName, parameters, ir) + " {~n")
				result.Append("    " + implementationName + "(self);~n")
				If ir.baseSpecialization Then
					result.Append("    ((BBClass *)&" + ir.baseSpecialization.readableAbiName + ")->dtor((BBOBJECT)self);~n")
				Else If directOrdinaryBase Then
					result.Append("    " + ordinaryBaseDescriptor + "->dtor((BBOBJECT)self);~n")
				Else
					result.Append("    bbObjectDtor((BBOBJECT)self);~n")
				End If
				result.Append("}~n~n")
			End If
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result.Append(TGenericCRoutines.EmitLocalRoutineSupport(constructor, constructor.body, ir, diagnostics))
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result.Append("void " + constructor.abiName + "_init(struct " + abiName + "_obj *self" + TGenericCDeclarations.TypeConstructorParameters(constructor, ir, True) + ");~n")
		Next
		If ir.constructors.length Then result.Append("~n")
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result.Append(EmitTypeConstructorInitializer(ir, constructor, diagnostics))
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result.Append(EmitTypeConstructorHelper(ir, constructor, diagnostics))
		Next
		Local interfaceTableName:String = "0"
		If ir.implementedInterfaces.length Or ir.implementedRuntimeInterfaces.length Then
			result.Append(EmitOwnedInterfaceTable(ir, diagnostics))
			interfaceTableName = "&" + abiName + "_itable"
		End If
		result.Append(TGenericCDebug.EmitGenericCoverageCatalog(ir))
		result.Append(TGenericCDebug.EmitGenericCoverageRegistration(ir))
		Local debugScopeName:String = abiName + "_debug_scope"
		result.Append(TGenericCReflection.EmitTypeReflectionSupport(ir, diagnostics))
		result.Append(TGenericCReflection.EmitThreadedStaticInitialization(ir, diagnostics, debugScopeName))
		Local objectSize:String = "0"
		Local fieldsOffset:String = "sizeof(void *)"
		If ir.fields.length Then
			Local firstField:TCompilerGenericFieldIr = ir.fields[0]
			Local lastField:TCompilerGenericFieldIr = ir.fields[ir.fields.length - 1]
			fieldsOffset = "offsetof(struct " + abiName + "_obj, " + firstField.abiName + ")"
			objectSize = "offsetof(struct " + abiName + "_obj, " + lastField.abiName + ") - " + fieldsOffset + " + sizeof(((struct " + abiName + "_obj *)0)->" + lastField.abiName + ")"
		End If
		Local hooks:String[]
		For Local hook:String = EachIn ["ToString", "Compare", "SendMessage", "HashCode", "Equals"]
			hooks :+ [DesktopGenericObjectHook(ir, hook, result)]
		Next
		result.Append("struct " + abiName + "_class " + abiName + " = {~n")
		Local superDescriptor:String = "&bbObjectClass"
		If ir.baseSpecialization Then superDescriptor = "(BBClass *)&" + ir.baseSpecialization.readableAbiName
		If directOrdinaryBase Then superDescriptor = ordinaryBaseDescriptor
		result.Append("    " + superDescriptor + ", bbObjectFree, (BBDebugScope *)&" + debugScopeName + ", sizeof(struct " + abiName + "_obj),~n")
		Local destructorName:String = "bbObjectDtor", hasDestructor:Int
		For Local lifecycleMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If lifecycleMethod.isDestructor Then
				destructorName = lifecycleMethod.abiName
				hasDestructor = True
				Exit
			End If
		Next
		result.Append("    (void (*)(BBOBJECT))" + abiName + "_ctor, (void (*)(BBOBJECT))" + destructorName + ",~n")
		result.Append("    " + ", ".Join(hooks) + ",~n")
		result.Append("    " + interfaceTableName + ", 0, " + objectSize + ", 0, " + fieldsOffset)
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If irMethod.isDestructor Then Continue
			If irMethod.ordinaryOwner.length Then
				result.Append(",~n    0")
			Else
				result.Append(",~n    " + irMethod.abiName)
			End If
		Next
		result.Append("~n};~n~n")
		Local allocator:String = "bbObjectAtomicNew"
		If HasManagedFields(ir) Then allocator = "bbObjectNew"
		result.Append("struct " + abiName + "_obj *" + abiName + "_New(BBClass *clas) {~n")
		result.Append("    return (struct " + abiName + "_obj *)" + allocator + "(clas);~n")
		result.Append("}~n~n")
		result.Append("void " + abiName + "_register(void) {~n")
		result.Append("    static int registered = 0;~n")
		result.Append("    if (!registered) {~n")
		result.Append("        registered = 1;~n")
		Local registrationIndent:String = "        "
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then
			result.Append("        BBOBJECT bmx_initialization_exception = (BBOBJECT)&bbNullObject;~n")
			result.Append("        bbExTry {~n")
			result.Append("        case 0: {~n")
			If ir.specialization.debugInstrumentation Then result.Append("            bbOnDebugPushExState();~n")
			result.Append("            " + TGenericCReflection.ThreadInitializationFlagName(ir) + " = 1;~n")
			registrationIndent = "            "
		End If
		If ir.baseSpecialization Then result.Append(registrationIndent + ir.baseSpecialization.readableAbiName + "_register();~n")
		If ir.ordinaryBase Then
			' Retain the ordinary descriptor's implementations, including private
			' slots. Methods overridden by specialization have their own entries.
			If Not hasDestructor Then result.Append(registrationIndent + abiName + ".dtor = " + ordinaryBaseDescriptor + "->dtor;~n")
			For Local hook:String = EachIn ["ToString", "Compare", "SendMessage", "HashCode", "Equals"]
				If Not GenericObjectHook(ir, hook.ToLower()) Then result.Append(registrationIndent + abiName + "." + hook + " = " + ordinaryBaseDescriptor + "->" + hook + ";~n")
			Next
			For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
				If Not irMethod.ordinaryOwner.length Then Continue
				Local slot:String = abiName + "." + irMethod.slotName
				' Published class layouts can have more slots than BBClass's
				' declared vfns array. Address the actual descriptor's slot bytes.
				Local sourceSlot:String = "(const char *)" + ordinaryBaseDescriptor + " + offsetof(BBClass, vfns) + " + irMethod.ordinarySlotIndex + " * sizeof(void *)"
				result.Append(registrationIndent + "memcpy(&" + slot + ", " + sourceSlot + ", sizeof " + slot + ");~n")
			Next
		End If
		For Local interfaceNode:TGenericSpecializationNode = EachIn ir.implementedInterfaces
			result.Append(registrationIndent + interfaceNode.readableAbiName + "_register();~n")
		Next
		result.Append(TGenericCReflection.EmitReferencedTypeRegistrations(ir, registrationIndent))
		result.Append(TGenericCReflection.EmitStaticFieldInitializers(ir, diagnostics, registrationIndent))
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result.Append(registrationIndent + TGenericCReflection.ThreadInitializationFlagName(ir) + " = 2;~n")
		Local reflectionDeclarationIndex:Int
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If staticField.declaringSpecialization <> ir.specialization Or Not TGenericCReflection.TemplateDebugTypeTag(staticField.semanticType, ir).length Then Continue
			If staticField.isThreadedGlobal Then result.Append(registrationIndent + debugScopeName + ".decls[" + reflectionDeclarationIndex + "].var_address = (void *)&" + staticField.abiName + ";~n")
			reflectionDeclarationIndex :+ 1
		Next
		result.Append(registrationIndent + "bbObjectRegisterType((BBClass *)&" + abiName + ");~n")
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then
			result.Append("            bbExLeave();~n")
			If ir.specialization.debugInstrumentation Then result.Append("            bbOnDebugPopExState();~n")
			result.Append("        } break;~n")
			result.Append("        case 1: {~n")
			If ir.specialization.debugInstrumentation Then result.Append("            bbOnDebugPopExState();~n")
			result.Append("            bmx_initialization_exception = bbExCatch();~n")
			result.Append("            registered = 0;~n")
			result.Append("            " + TGenericCReflection.ThreadInitializationFlagName(ir) + " = 0;~n")
			result.Append("            bbExThrow((BBObject *)bmx_initialization_exception);~n")
			result.Append("        } break;~n")
			result.Append("        }~n")
		End If
		result.Append("    }~n")
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result.Append("    " + TGenericCDeclarations.ThreadInitializationName(ir) + "();~n")
		result.Append("}~n")
		Return result.ToString()
	End Function

	Function EmitEmbeddedTypeImplementationUnit:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, declarationText:String = "")
		Local abiName:String = ir.specialization.readableAbiName
		Local result:TStringBuilder = New TStringBuilder(8192)
		result.Append(TGenericCDeclarations.UnitPreamble(ir, True))
		Local runtimeDeclarationText:String = TGenericCRoutines.EmitOrdinaryRuntimeTypeDeclarationsForMembers(ir, diagnostics)
		If runtimeDeclarationText.length Then result.Append(runtimeDeclarationText + "~n")
		If Not declarationText.length Then declarationText = TGenericCDeclarations.EmitEmbeddedTypeDeclarations(ir, diagnostics)
		result.Append(declarationText + "~n")
		Local ordinaryDeclarations:TMap = New TMap
		Local ordinaryDeclarationText:String
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			ordinaryDeclarationText :+ TGenericCDeclarations.EmitReferencedCallDeclarations(constructor.body, ir, ordinaryDeclarations, diagnostics)
		Next
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			ordinaryDeclarationText :+ TGenericCDeclarations.EmitReferencedCallDeclarations(genericMethod.body, ir, ordinaryDeclarations, diagnostics)
		Next
		If ordinaryDeclarationText.length Then result.Append(ordinaryDeclarationText + "~n")
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If genericMethod.declaringSpecialization And genericMethod.declaringSpecialization <> ir.specialization Then Continue
			result.Append(TGenericCRoutines.EmitLocalRoutineSupport(genericMethod, genericMethod.body, ir, diagnostics))
			Local parameters:String
			If Not genericMethod.isTypeFunction Then parameters = "struct " + abiName + "_obj *self"
			For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
				If parameters.length Then parameters :+ ", "
				parameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			If Not parameters.length Then parameters = "void"
			result.Append(TGenericCStatements.EmitGenericGdbLineDirective(genericMethod.source, ir, "") + TGenericCTypes.CFunctionDeclaration(genericMethod.returnType, genericMethod.abiName, parameters, ir) + " {~n")
			If Not genericMethod.isTypeFunction Then result.Append("    (void)self;~n")
			For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
				result.Append("    (void)" + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n")
			Next
			result.Append(TGenericCStatements.EmitBody(genericMethod.body, ir, genericMethod, diagnostics))
			result.Append("}~n~n")
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result.Append(TGenericCRoutines.EmitLocalRoutineSupport(constructor, constructor.body, ir, diagnostics))
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result.Append(EmitTypeConstructorInitializer(ir, constructor, diagnostics))
		Next
		If TGenericCDeclarations.EmbeddedGenericTypeHasFinalizer(ir) Then
			result.Append("void " + TGenericCDeclarations.EmbeddedGenericFinalizerName(ir.specialization) + "(void *object) {~n")
			Local ownDestructor:TCompilerGenericMethodIr = EmbeddedGenericOwnDestructor(ir)
			If ownDestructor Then result.Append("    " + ownDestructor.abiName + "((struct " + abiName + "_obj *)object);~n")
			If ir.baseSpecialization Then
				Local baseIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(ir.baseSpecialization, diagnostics)
				If TGenericCDeclarations.EmbeddedGenericTypeHasFinalizer(baseIr) Then result.Append("    " + TGenericCDeclarations.EmbeddedGenericFinalizerName(ir.baseSpecialization) + "(object);~n")
			End If
			result.Append("}~n~n")
		End If
		result.Append(EmitEmbeddedGenericObjectHooks(ir))
		Local methodCount:Int
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If Not genericMethod.isDestructor Then methodCount :+ 1
		Next
		Local methodTable:String = "0"
		If methodCount Then
			methodTable = abiName + "_methods"
			result.Append("static const BMXEmbeddedMethod " + methodTable + "[" + methodCount + "] = {~n")
			For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
				If genericMethod.isDestructor Then Continue
				result.Append("    (BMXEmbeddedMethod)" + genericMethod.abiName + ",~n")
			Next
			result.Append("};~n")
		End If
		Local referenceCount:Int
		Local arrayCount:Int
		Local stringCount:Int
		Local valueFieldCount:Int
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			If genericField.semanticType.kind = TEMPLATE_TYPE_ARRAY Then
				arrayCount :+ 1
			Else If TGenericCTypes.StringTemplateType(genericField.semanticType) Then
				stringCount :+ 1
			Else If TGenericCTypes.EmbeddedGenericStructValueType(genericField.semanticType, ir) Then
				valueFieldCount :+ 1
			Else If TGenericCTypes.ManagedReferenceType(genericField.semanticType, ir) Then
				referenceCount :+ 1
			End If
		Next
		Local referenceOffsets:String = "0"
		If referenceCount Then
			referenceOffsets = abiName + "_references"
			result.Append("static const uint32_t " + referenceOffsets + "[" + referenceCount + "] = {~n")
			For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
				If genericField.semanticType.kind = TEMPLATE_TYPE_ARRAY Or TGenericCTypes.StringTemplateType(genericField.semanticType) Or Not TGenericCTypes.ManagedReferenceType(genericField.semanticType, ir) Then Continue
				result.Append("    (uint32_t)offsetof(struct " + abiName + "_obj, " + genericField.abiName + "),~n")
			Next
			result.Append("};~n")
		End If
		Local arrayOffsets:String = "0"
		If arrayCount Then
			arrayOffsets = abiName + "_arrays"
			result.Append("static const uint32_t " + arrayOffsets + "[" + arrayCount + "] = {~n")
			For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
				If genericField.semanticType.kind = TEMPLATE_TYPE_ARRAY Then result.Append("    (uint32_t)offsetof(struct " + abiName + "_obj, " + genericField.abiName + "),~n")
			Next
			result.Append("};~n")
		End If
		Local stringOffsets:String = "0"
		If stringCount Then
			stringOffsets = abiName + "_strings"
			result.Append("static const uint32_t " + stringOffsets + "[" + stringCount + "] = {~n")
			For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
				If TGenericCTypes.StringTemplateType(genericField.semanticType) Then result.Append("    (uint32_t)offsetof(struct " + abiName + "_obj, " + genericField.abiName + "),~n")
			Next
			result.Append("};~n")
		End If
		Local valueFields:String = "0"
		If valueFieldCount Then
			valueFields = abiName + "_value_fields"
			result.Append("static const BMXEmbeddedValueField " + valueFields + "[" + valueFieldCount + "] = {~n")
			For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
				If Not TGenericCTypes.EmbeddedGenericStructValueType(genericField.semanticType, ir) Then Continue
				result.Append("    { (uint32_t)offsetof(struct " + abiName + "_obj, " + genericField.abiName + "), 0, 1, BMX_EMBEDDED_VALUE_STRUCT, " + TGenericCDebug.EmbeddedGenericValueDescriptor(genericField.semanticType, ir) + " },~n")
			Next
			result.Append("};~n")
		End If
		Local interfaceEntries:String = "0"
		Local interfaceCount:Int = ir.implementedInterfaces.length + ir.implementedRuntimeInterfaces.length
		If interfaceCount Then
			interfaceEntries = abiName + "_interfaces"
			For Local interfaceIndex:Int = 0 Until ir.implementedInterfaces.length
				Local interfaceNode:TGenericSpecializationNode = ir.implementedInterfaces[interfaceIndex]
				Local requirements:TCompilerGenericMethodIr[] = TCompilerGenericSpecializationLowerer.EffectiveInterfaceMethods(interfaceNode, ir, diagnostics)
				Local interfaceMethods:String = interfaceEntries + "_" + interfaceIndex
				If requirements.length Then
					result.Append("static const BMXEmbeddedMethod " + interfaceMethods + "[" + requirements.length + "] = {~n")
					For Local requirement:TCompilerGenericMethodIr = EachIn requirements
						Local implementation:TCompilerGenericMethodIr
						For Local candidate:TCompilerGenericMethodIr = EachIn ir.methods
							If TCompilerGenericSpecializationLowerer.ImplementationMatchesRequirement(candidate, requirement, ir) Then implementation = candidate; Exit
						Next
						If implementation Then
							result.Append("    (BMXEmbeddedMethod)" + implementation.abiName + ",~n")
						Else If requirement.interfaceMethodKind = TEMPLATE_INTERFACE_METHOD_DEFAULT Then
							result.Append("    (BMXEmbeddedMethod)" + requirement.abiName + ",~n")
						Else
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericEmbeddedTypeImplementationInterfaceMethod(ir.specialization.artifact.identity.qualifiedName, requirement.name))]
							result.Append("    0,~n")
						End If
					Next
					result.Append("};~n")
				Else
					interfaceMethods = "0"
				End If
			Next
			Local declaredDefaults:TMap = New TMap
			For Local runtimeIndex:Int = 0 Until ir.implementedRuntimeInterfaces.length
				Local runtimeInterface:TTemplateTypeReference = ir.implementedRuntimeInterfaces[runtimeIndex]
				Local reference:TGenericTemplateInheritanceReference = TCompilerGenericSpecializationLowerer.RuntimeInterfaceReferenceForAbi(ir.specialization, runtimeInterface.runtimeAbiName)
				Local interfaceMethods:String = interfaceEntries + "_" + (ir.implementedInterfaces.length + runtimeIndex)
				If Not reference Then Continue
				If Not reference.runtimeInterfaceSlots.length And runtimeInterface.runtimeAbiName.ToLower() = "brl_blitz_icloseable" Then
					Local implementation:TCompilerGenericMethodIr
					For Local candidate:TCompilerGenericMethodIr = EachIn ir.methods
						If candidate.name.ToLower() = "close" And candidate.parameters.length = 0 Then implementation = candidate; Exit
					Next
					If implementation Then
						result.Append("static const BMXEmbeddedMethod " + interfaceMethods + "[1] = { (BMXEmbeddedMethod)" + implementation.abiName + " };~n")
					Else
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericEmbeddedTypeNotImplementIcloseableClose(ir.specialization.artifact.identity.qualifiedName))]
					End If
					Continue
				End If
				If Not reference.runtimeInterfaceSlots.length Then Continue
				For Local slot:TGenericTemplateMember = EachIn reference.runtimeInterfaceSlots
					If slot.interfaceMethodKind <> TEMPLATE_INTERFACE_METHOD_DEFAULT Or Not slot.linkageName.length Or declaredDefaults.Contains(slot.linkageName) Then Continue
					Local parameters:String = "BMXEmbeddedObject *self"
					For Local parameter:TGenericTemplateValueParameter = EachIn slot.parameters
						parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
					Next
					result.Append("extern " + TGenericCTypes.CFunctionDeclaration(slot.semanticType, slot.linkageName, parameters, ir) + ";~n")
					declaredDefaults.Insert(slot.linkageName, slot)
				Next
				result.Append("static const BMXEmbeddedMethod " + interfaceMethods + "[" + reference.runtimeInterfaceSlots.length + "] = {~n")
				For Local slot:TGenericTemplateMember = EachIn reference.runtimeInterfaceSlots
					Local requirement:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
					requirement.name = slot.name
					requirement.returnType = slot.semanticType
					requirement.parameters = slot.parameters
					Local implementation:TCompilerGenericMethodIr
					For Local candidate:TCompilerGenericMethodIr = EachIn ir.methods
						If TCompilerGenericSpecializationLowerer.ImplementationMatchesRequirement(candidate, requirement, ir) Then implementation = candidate; Exit
					Next
					If implementation Then
						result.Append("    (BMXEmbeddedMethod)" + implementation.abiName + ",~n")
					Else If slot.interfaceMethodKind = TEMPLATE_INTERFACE_METHOD_DEFAULT And slot.linkageName.length Then
						result.Append("    (BMXEmbeddedMethod)" + slot.linkageName + ",~n")
					Else
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericEmbeddedTypeImplementationOrdinaryInterfaceMethod(ir.specialization.artifact.identity.qualifiedName, slot.name))]
						result.Append("    0,~n")
					End If
				Next
				result.Append("};~n")
			Next
			result.Append("static const BMXEmbeddedInterfaceEntry " + interfaceEntries + "[" + interfaceCount + "] = {~n")
			For Local interfaceIndex:Int = 0 Until ir.implementedInterfaces.length
				Local interfaceNode:TGenericSpecializationNode = ir.implementedInterfaces[interfaceIndex]
				Local requirements:TCompilerGenericMethodIr[] = TCompilerGenericSpecializationLowerer.EffectiveInterfaceMethods(interfaceNode, ir, diagnostics)
				Local interfaceMethods:String = interfaceEntries + "_" + interfaceIndex
				If Not requirements.length Then interfaceMethods = "0"
				result.Append("    { &" + interfaceNode.readableAbiName + "_ifc, " + interfaceMethods + ", " + requirements.length + " },~n")
			Next
			For Local runtimeIndex:Int = 0 Until ir.implementedRuntimeInterfaces.length
				Local runtimeInterface:TTemplateTypeReference = ir.implementedRuntimeInterfaces[runtimeIndex]
				Local reference:TGenericTemplateInheritanceReference = TCompilerGenericSpecializationLowerer.RuntimeInterfaceReferenceForAbi(ir.specialization, runtimeInterface.runtimeAbiName)
				Local methodCount:Int
				If reference Then methodCount = reference.runtimeInterfaceSlots.length
				If Not methodCount And runtimeInterface.runtimeAbiName.ToLower() = "brl_blitz_icloseable" Then methodCount = 1
				Local interfaceMethods:String = "0"
				If methodCount Then interfaceMethods = interfaceEntries + "_" + (ir.implementedInterfaces.length + runtimeIndex)
				result.Append("    { &" + runtimeInterface.runtimeAbiName + "_ifc, " + interfaceMethods + ", " + methodCount + " },~n")
			Next
			result.Append("};~n")
		End If
		result.Append("const BMXEmbeddedTypeDescriptor " + abiName + "_type = {~n")
		result.Append("    .name = " + TGenericCTypes.CQuoted(TGenericCTypes.SpecializationDisplayName(ir.specialization)) + ", .abi_name = " + TGenericCTypes.CQuoted(abiName) + ", .instance_size = (uint32_t)sizeof(struct " + abiName + "_obj),~n")
		Local superDescriptor:String = "0"
		If ir.baseSpecialization Then superDescriptor = "&" + ir.baseSpecialization.readableAbiName + "_type"
		result.Append("    .super = " + superDescriptor + ", .methods = " + methodTable + ", .method_count = " + methodCount + ",~n")
		result.Append("    .interfaces = " + interfaceEntries + ", .interface_count = " + interfaceCount + ", .reference_offsets = " + referenceOffsets + ", .reference_count = " + referenceCount + ",~n")
		result.Append("    .array_offsets = " + arrayOffsets + ", .array_count = " + arrayCount + ", .string_offsets = " + stringOffsets + ", .string_count = " + stringCount + ",~n")
		Local finalizerFlags:String = "0"
		Local finalizer:String = "0"
		If TGenericCDeclarations.EmbeddedGenericTypeHasFinalizer(ir) Then
			finalizerFlags = "BMX_EMBEDDED_TYPE_FLAG_HAS_FINALIZER"
			finalizer = TGenericCDeclarations.EmbeddedGenericFinalizerName(ir.specialization)
		End If
		Local toStringHook:String = "0"
		Local compareHook:String = "0"
		Local sendMessageHook:String = "0"
		Local hashCodeHook:String = "0"
		Local equalsHook:String = "0"
		If GenericObjectHook(ir, "tostring") Then toStringHook = EmbeddedGenericObjectHookName(ir.specialization, "to_string")
		If GenericObjectHook(ir, "compare") Then compareHook = EmbeddedGenericObjectHookName(ir.specialization, "compare")
		If GenericObjectHook(ir, "sendmessage") Then sendMessageHook = EmbeddedGenericObjectHookName(ir.specialization, "send_message")
		If GenericObjectHook(ir, "hashcode") Then hashCodeHook = EmbeddedGenericObjectHookName(ir.specialization, "hash_code")
		If GenericObjectHook(ir, "equals") Then equalsHook = EmbeddedGenericObjectHookName(ir.specialization, "equals")
		result.Append("    .value_fields = " + valueFields + ", .value_field_count = " + valueFieldCount + ", .flags = " + finalizerFlags + ", .trace = 0, .finalizer = " + finalizer + ", .to_string = " + toStringHook + ",~n")
		result.Append("    .compare = " + compareHook + ", .send_message = " + sendMessageHook + ", .hash_code = " + hashCodeHook + ", .equals = " + equalsHook + "~n};~n~n")
		result.Append("static void " + abiName + "_initialize(struct " + abiName + "_obj *self) {~n")
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			result.Append("    self->" + genericField.abiName + " = " + TGenericCReflection.FieldInitializerValue(genericField, ir, diagnostics) + ";~n")
		Next
		result.Append("}~n~n")
		result.Append("void _" + abiName + "_EmbeddedBaseInit(struct " + abiName + "_obj *self) { " + abiName + "_initialize(self); }~n")
		result.Append("struct " + abiName + "_obj *" + abiName + "_New(void) {~n")
		result.Append(EmitEmbeddedTypeAllocationBody(ir, Null))
		result.Append("}~n~n")
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result.Append("struct " + abiName + "_obj *" + constructor.abiName + "(" + TGenericCDeclarations.EmbeddedTypeConstructorParameters(constructor, ir, True) + ") {~n")
			result.Append(EmitEmbeddedTypeAllocationBody(ir, constructor))
			result.Append("}~n~n")
		Next
		result.Append("void " + abiName + "_register(void) {}~n")
		Return result.ToString()
	End Function

	Function EmbeddedGenericOwnDestructor:TCompilerGenericMethodIr(ir:TCompilerGenericSpecializationIr)
		If Not ir Then Return Null
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If genericMethod.isDestructor And genericMethod.declaringSpecialization = ir.specialization Then Return genericMethod
		Next
		Return Null
	End Function

	Function EmbeddedGenericObjectHookName:String(node:TGenericSpecializationNode, hookName:String)
		If Not node Then Return ""
		Return node.readableAbiName + "_" + hookName
	End Function

	Function GenericObjectHook:TCompilerGenericMethodIr(ir:TCompilerGenericSpecializationIr, hookName:String)
		For Local candidate:TCompilerGenericMethodIr = EachIn ir.methods
			If candidate.name.ToLower() = hookName And TGenericCExpressions.IsGenericObjectHook(candidate) Then Return candidate
		Next
		Return Null
	End Function

	Function DesktopGenericObjectHook:String(ir:TCompilerGenericSpecializationIr, hookName:String, output:TStringBuilder)
		Local target:TCompilerGenericMethodIr = GenericObjectHook(ir, hookName.ToLower())
		If Not target Then Return "bbObject" + hookName
		Local adapter:String = "bmx_object_slot_" + ir.specialization.readableAbiName + "_" + hookName
		Local declaringNode:TGenericSpecializationNode = target.declaringSpecialization
		If Not declaringNode Then declaringNode = ir.specialization
		Local arguments:String = "(struct " + declaringNode.readableAbiName + "_obj *)object"
		Local parameters:String = "BBOBJECT object"
		For Local index:Int = 0 Until target.parameters.length
			parameters :+ ", BBOBJECT arg" + index
			arguments :+ ", arg" + index
		Next
		output.Append("static " + TGenericCTypes.CType(target.returnType, ir) + " " + adapter + "(" + parameters + ") {~n")
		output.Append("    return " + target.abiName + "(" + arguments + ");~n}~n~n")
		Return adapter
	End Function

	Function EmitEmbeddedGenericObjectHooks:String(ir:TCompilerGenericSpecializationIr)
		If Not ir Then Return ""
		Local result:String
		Local toStringMethod:TCompilerGenericMethodIr = GenericObjectHook(ir, "tostring")
		If toStringMethod Then
			Local owner:TGenericSpecializationNode = toStringMethod.declaringSpecialization
			If Not owner Then owner = ir.specialization
			result :+ "static const BMXEmbeddedString *" + EmbeddedGenericObjectHookName(ir.specialization, "to_string") + "(void *object) {~n"
			result :+ "    return " + toStringMethod.abiName + "((struct " + owner.readableAbiName + "_obj *)object);~n}~n~n"
		End If
		Local compareMethod:TCompilerGenericMethodIr = GenericObjectHook(ir, "compare")
		If compareMethod Then
			Local owner:TGenericSpecializationNode = compareMethod.declaringSpecialization
			If Not owner Then owner = ir.specialization
			result :+ "static int32_t " + EmbeddedGenericObjectHookName(ir.specialization, "compare") + "(void *object, void *other) {~n"
			result :+ "    return " + compareMethod.abiName + "((struct " + owner.readableAbiName + "_obj *)object, (" + TGenericCTypes.CType(compareMethod.parameters[0].semanticType, ir) + ")other);~n}~n~n"
		End If
		Local sendMessageMethod:TCompilerGenericMethodIr = GenericObjectHook(ir, "sendmessage")
		If sendMessageMethod Then
			Local owner:TGenericSpecializationNode = sendMessageMethod.declaringSpecialization
			If Not owner Then owner = ir.specialization
			result :+ "static void *" + EmbeddedGenericObjectHookName(ir.specialization, "send_message") + "(void *object, void *message, void *source) {~n"
			result :+ "    return " + sendMessageMethod.abiName + "((struct " + owner.readableAbiName + "_obj *)object, (" + TGenericCTypes.CType(sendMessageMethod.parameters[0].semanticType, ir) + ")message, (" + TGenericCTypes.CType(sendMessageMethod.parameters[1].semanticType, ir) + ")source);~n}~n~n"
		End If
		Local hashCodeMethod:TCompilerGenericMethodIr = GenericObjectHook(ir, "hashcode")
		If hashCodeMethod Then
			Local owner:TGenericSpecializationNode = hashCodeMethod.declaringSpecialization
			If Not owner Then owner = ir.specialization
			result :+ "static uint32_t " + EmbeddedGenericObjectHookName(ir.specialization, "hash_code") + "(void *object) {~n"
			result :+ "    return " + hashCodeMethod.abiName + "((struct " + owner.readableAbiName + "_obj *)object);~n}~n~n"
		End If
		Local equalsMethod:TCompilerGenericMethodIr = GenericObjectHook(ir, "equals")
		If equalsMethod Then
			Local owner:TGenericSpecializationNode = equalsMethod.declaringSpecialization
			If Not owner Then owner = ir.specialization
			result :+ "static int32_t " + EmbeddedGenericObjectHookName(ir.specialization, "equals") + "(void *object, void *other) {~n"
			result :+ "    return " + equalsMethod.abiName + "((struct " + owner.readableAbiName + "_obj *)object, (" + TGenericCTypes.CType(equalsMethod.parameters[0].semanticType, ir) + ")other);~n}~n~n"
		End If
		Return result
	End Function

	Function EmitEmbeddedTypeAllocationBody:String(ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr)
		Local abiName:String = ir.specialization.readableAbiName
		Local result:String = "    struct " + abiName + "_obj *self = (struct " + abiName + "_obj *)&bmx_embedded_null_object;~n"
		Local rootSlots:String[] = ["{ (void *)&self, BMX_EMBEDDED_ROOT_OBJECT, 0 }"]
		If constructor Then
			For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
				If Not TGenericCTypes.ManagedReferenceType(parameter.semanticType, ir) And Not TGenericCTypes.EmbeddedGenericStructValueType(parameter.semanticType, ir) Then Continue
				Local parameterName:String = TCompilerAbiNamer.Sanitize(parameter.name)
				Local address:String = "&" + parameterName
				If parameter.passingMode = PARAMETER_PASS_VAR Then address = parameterName
				Local slot:String = TGenericCDebug.EmbeddedGenericRootSlot(parameter.semanticType, address, ir)
				If slot.length Then rootSlots :+ [slot]
			Next
		End If
		result :+ "    BMXEmbeddedRootFrame bmx_embedded_new_root_frame;~n"
		result :+ "    BMXEmbeddedRootSlot bmx_embedded_new_root_slots[" + rootSlots.length + "] = { "
		For Local index:Int = 0 Until rootSlots.length
			If index Then result :+ ", "
			result :+ rootSlots[index]
		Next
		result :+ " };~n"
		result :+ "    bmx_embedded_root_frame_enter(&bmx_embedded_new_root_frame, bmx_embedded_new_root_slots, " + rootSlots.length + ");~n"
		result :+ "    self = (struct " + abiName + "_obj *)bmx_embedded_object_allocate(&" + abiName + "_type);~n"
		result :+ "    if ((void *)self == (void *)&bmx_embedded_null_object) { bmx_embedded_root_frame_leave(&bmx_embedded_new_root_frame); return self; }~n"
		result :+ "    " + abiName + "_initialize(self);~n"
		If constructor Then
			result :+ "    " + constructor.abiName + "_init(self"
			For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
				result :+ ", " + TCompilerAbiNamer.Sanitize(parameter.name)
			Next
			result :+ ");~n"
		End If
		result :+ "    bmx_embedded_root_frame_leave(&bmx_embedded_new_root_frame);~n    return self;~n"
		Return result
	End Function

	Function EmitTypeConstructorHelper:String(ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var)
		Local abiName:String = ir.specialization.readableAbiName
		Local allocator:String = "bbObjectAtomicNew"
		If HasManagedFields(ir) Then allocator = "bbObjectNew"
		If constructor.ordinaryConstructorAbiName.length Then allocator :+ "NC"
		Local result:String = "struct " + abiName + "_obj *" + constructor.abiName + "(BBClass *clas" + TGenericCDeclarations.TypeConstructorParameters(constructor, ir, True) + ") {~n"
		result :+ "    struct " + abiName + "_obj *self = (struct " + abiName + "_obj *)" + allocator + "(clas);~n"
		result :+ "    " + constructor.abiName + "_init(self"
		For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
			result :+ ", " + TCompilerAbiNamer.Sanitize(parameter.name)
		Next
		result :+ ");~n"
		result :+ "    return self;~n}~n~n"
		Return result
	End Function

	Function EmitTypeConstructorInitializer:String(ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var)
		Local abiName:String = ir.specialization.readableAbiName
		Local result:String
		If constructor.ordinaryConstructorAbiName.length Then
			Local ordinaryType:String = "struct " + constructor.ordinaryConstructorOwner + "_obj"
			result :+ ordinaryType + ";~n"
			result :+ "extern void " + constructor.ordinaryConstructorAbiName + "(" + ordinaryType + " *self" + TGenericCDeclarations.TypeConstructorParameters(constructor, ir, True) + ");~n"
		End If
		result :+ TGenericCStatements.EmitGenericGdbLineDirective(constructor.source, ir, "") + "void " + constructor.abiName + "_init(struct " + abiName + "_obj *self" + TGenericCDeclarations.TypeConstructorParameters(constructor, ir, True) + ") {~n"
		For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
			result :+ "    (void)" + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n"
		Next
		If constructor.ordinaryConstructorAbiName.length Then
			If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result :+ "    " + TGenericCDeclarations.ThreadInitializationName(ir) + "();~n"
			result :+ "    " + constructor.ordinaryConstructorAbiName + "((struct " + constructor.ordinaryConstructorOwner + "_obj *)self"
			For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
				result :+ ", " + TCompilerAbiNamer.Sanitize(parameter.name)
			Next
			result :+ ");~n"
			result :+ "    " + abiName + "_initialize_fields(self);~n"
		Else If constructor.delegatedConstructor Then
			Local delegatedOwner:TGenericSpecializationNode = constructor.delegatedConstructorSpecialization
			If Not delegatedOwner Then delegatedOwner = ir.specialization
			result :+ "    " + constructor.delegatedConstructor.abiName + "_init((struct " + delegatedOwner.readableAbiName + "_obj *)self"
			If constructor.isInheritedConstructorForwarder Then
				For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
					result :+ ", " + TCompilerAbiNamer.Sanitize(parameter.name)
				Next
			Else
				For Local index:Int = 0 Until constructor.delegationArguments.length
					result :+ ", " + TGenericCExpressions.EmitCallArgument(constructor.delegationArguments[index], constructor.delegatedConstructor.parameters[index], ir, constructor, diagnostics, New TMap)
				Next
			End If
			result :+ ");~n"
		End If
		result :+ EmitTypeConstructorBody(constructor.body, ir, constructor, diagnostics)
		result :+ "}~n~n"
		Return result
	End Function

	Function EmitTypeConstructorBody:String(body:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not body Or body.kind <> TEMPLATE_NODE_BLOCK Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3023", TBccMessages.GenericTypeConstructorBodyNotBoundTemplateBlock())]
			Return ""
		End If
		Local filtered:TGenericTemplateNode = New TGenericTemplateNode
		filtered.kind = TEMPLATE_NODE_BLOCK
		For Local child:TGenericTemplateNode = EachIn body.children
			If child.kind <> TEMPLATE_NODE_CONSTRUCTOR_DELEGATION Then filtered.children :+ [child]
		Next
		' Constructor initializers use the same debug-local ownership as ordinary
		' methods. In debug mode loop declarations are hoisted into the function
		' scope so their debugger records have stable addresses; bypassing
		' EmitBody left those names assigned but undeclared.
		Return TGenericCStatements.EmitBody(filtered, ir, constructor, diagnostics)
	End Function

	Function EmitRoutineImplementationUnit:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, declarationText:String = "")
		Local result:TStringBuilder = New TStringBuilder(4096)
		result.Append(TGenericCDeclarations.UnitPreamble(ir))
		Local emittedRuntimeTypes:TMap = New TMap
		Local runtimeDeclarationText:String = TGenericCRoutines.EmitOrdinaryRuntimeTypeDeclarations(ir.routine.body, emittedRuntimeTypes, diagnostics, ir)
		runtimeDeclarationText :+ TGenericCRoutines.EmitOrdinaryRoutineSignatureTypes(ir, emittedRuntimeTypes, diagnostics)
		' Direct generic method calls can target a method declared by an
		' ordinary base Type even when the body receiver is the derived Type.
		' Forward-declare every referenced routine receiver before any
		' prototypes so repeated C declarations share one tag identity.
		For Local referencedRoutine:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If Not referencedRoutine.artifact.identity Or referencedRoutine.artifact.identity.declarationKind <> GENERIC_DECLARATION_ROUTINE Then Continue
			Local referencedRoutineIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referencedRoutine, diagnostics)
			If referencedRoutineIr And referencedRoutineIr.routine Then
				Local referencedOwner:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(referencedRoutineIr.routine.receiverType, referencedRoutineIr)
				If referencedOwner Then runtimeDeclarationText :+ "struct " + referencedOwner.readableAbiName + "_obj;~n"
				runtimeDeclarationText :+ TGenericCRoutines.EmitOrdinaryRoutineSignatureTypes(referencedRoutineIr, emittedRuntimeTypes, diagnostics)
			End If
		Next
		If runtimeDeclarationText.length Then result.Append(runtimeDeclarationText + "~n")
		Local ownerDeclarationText:String = TGenericCRoutines.EmitRoutineOwnerDeclaration(ir, diagnostics)
		If ownerDeclarationText.length Then result.Append(ownerDeclarationText + "~n")
		Local emittedTypes:TMap = New TMap
		Local emittedClassLayouts:TMap = New TMap
		' A referenced Struct used by value in a routine local, StaticArray, or
		' expression must be complete in this translation unit. Its separately
		' owned implementation unit remains the sole owner of constructor bodies.
		Local emittedStructs:TMap = New TMap
		Local visitingStructs:TMap = New TMap
		For Local referencedStruct:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If referencedStruct.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT Then Continue
			Local referencedStructIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referencedStruct, diagnostics)
			If referencedStructIr Then result.Append(TGenericCDeclarations.EmitStructDeclarationTree(referencedStructIr, emittedStructs, visitingStructs, diagnostics) + "~n")
		Next
		For Local referencedType:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If TGenericCTypes.IsRoutineSpecialization(referencedType) Then Continue
			If referencedType.IsAbiReferenceOnly() Then Continue
			If referencedType.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_CLASS Or emittedTypes.Contains(referencedType.key.CanonicalName()) Then Continue
			Local referencedTypeIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referencedType, diagnostics)
			If referencedTypeIr Then result.Append(TGenericCDeclarations.EmitDeclarations(referencedTypeIr, diagnostics, False, False, emittedClassLayouts) + "~n")
			emittedTypes.Insert(referencedType.key.CanonicalName(), referencedType)
		Next
		Local emittedInterfaces:TMap = New TMap
		Local emittedAnyInterface:Int
		For Local referencedInterface:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If referencedInterface.IsAbiReferenceOnly() Then Continue
			If referencedInterface.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_INTERFACE Or emittedInterfaces.Contains(referencedInterface.key.CanonicalName()) Then Continue
			result.Append(TGenericCDeclarations.EmitReferencedInterfaceDeclarations(referencedInterface, ir, diagnostics))
			emittedInterfaces.Insert(referencedInterface.key.CanonicalName(), referencedInterface)
			emittedAnyInterface = True
		Next
		If emittedAnyInterface Then result.Append("~n")
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If Not referenced.artifact.identity Or referenced.artifact.identity.declarationKind <> GENERIC_DECLARATION_ROUTINE Then Continue
			Local referencedIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referenced, diagnostics)
			If referencedIr Then result.Append(TGenericCDeclarations.EmitRoutineDeclarations(referencedIr, diagnostics))
		Next
		If ir.referencedSpecializations.length Then result.Append("~n")
		Local ordinaryDeclarations:TMap = New TMap
		Local ordinaryDeclarationText:String = TGenericCDeclarations.EmitReferencedCallDeclarations(ir.routine.body, ir, ordinaryDeclarations, diagnostics)
		If ordinaryDeclarationText.length Then result.Append(ordinaryDeclarationText + "~n")
		If Not declarationText.length Then declarationText = TGenericCDeclarations.EmitRoutineDeclarations(ir, diagnostics)
		result.Append(declarationText + "~n")
		result.Append(EmitGenericDataSupport(ir, diagnostics))
		Local routine:TCompilerGenericMethodIr = ir.routine
		If ir.specialization.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Or Not routine.body Then
			result.Append(TGenericCRoutines.EmitLocalRoutineSupport(routine, routine.body, ir, diagnostics))
			result.Append(TGenericCRoutines.EmitMethodDispatcher(ir, diagnostics))
			result.Append(TGenericCDebug.EmitGenericCoverageCatalog(ir))
			result.Append(TGenericCDebug.EmitGenericCoverageRegistration(ir))
			Return result.ToString()
		End If
		result.Append(TGenericCRoutines.EmitLocalRoutineSupport(routine, routine.body, ir, diagnostics))
		Local routineParameters:String
		If routine.receiverType Then
			routineParameters :+ TGenericCDeclarations.RoutineReceiverCType(routine, ir) + " self"
			If routine.parameters.length Then routineParameters :+ ", "
		Else If Not routine.parameters.length Then
			routineParameters :+ "void"
		End If
		If routine.parameters.length Then
			For Local index:Int = 0 Until routine.parameters.length
				If index Then routineParameters :+ ", "
				Local parameter:TGenericTemplateValueParameter = routine.parameters[index]
				routineParameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
		End If
		If TGenericCIterators.GenericNodeContainsYield(routine.body) Then
			result.Append(TGenericCRoutines.EmitGenericIteratorRoutineImplementation(ir, routine, routineParameters, diagnostics))
			result.Append(TGenericCDebug.EmitGenericCoverageCatalog(ir))
			result.Append(TGenericCDebug.EmitGenericCoverageRegistration(ir))
			result.Append(TGenericCRoutines.EmitDynamicImplementationRegistrations(ir, diagnostics))
			Return result.ToString()
		End If
		result.Append(TGenericCStatements.EmitGenericGdbLineDirective(routine.source, ir, "") + TGenericCTypes.CFunctionDeclaration(routine.returnType, routine.abiName, routineParameters, ir) + " {~n")
		If routine.receiverType Then result.Append("    (void)self;~n")
		For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
			result.Append("    (void)" + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n")
		Next
		result.Append(TGenericCStatements.EmitBody(routine.body, ir, routine, diagnostics))
		result.Append("}~n")
		result.Append(TGenericCDebug.EmitGenericCoverageCatalog(ir))
		result.Append(TGenericCDebug.EmitGenericCoverageRegistration(ir))
		result.Append(TGenericCRoutines.EmitDynamicImplementationRegistrations(ir, diagnostics))
		Return result.ToString()
	End Function

	Function EmitStructImplementationUnit:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, declarationText:String = "")
		If TGenericCTypes.EmbeddedTarget(ir) Then Return EmitEmbeddedStructImplementationUnit(ir, diagnostics, declarationText)
		Local abiName:String = ir.specialization.readableAbiName
		Local result:String = TGenericCDeclarations.UnitPreamble(ir, True)
		Local runtimeDeclarationText:String = TGenericCRoutines.EmitOrdinaryRuntimeTypeDeclarationsForMembers(ir, diagnostics)
		If runtimeDeclarationText.length Then result :+ runtimeDeclarationText + "~n"
		If Not declarationText.length Then declarationText = TGenericCDeclarations.EmitStructDeclarations(ir, diagnostics)
		result :+ declarationText + "~n"
		result :+ TGenericCRoutines.EmitStructComparisons(ir)
		' Registration walks every closed type reference. Publish Interface
		' registration and method-table declarations before those generated calls.
		For Local referencedInterface:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If referencedInterface.IsAbiReferenceOnly() Or referencedInterface.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_INTERFACE Then Continue
			result :+ TGenericCDeclarations.EmitReferencedInterfaceDeclarations(referencedInterface, ir, diagnostics) + "~n"
		Next
		result :+ EmitStaticFieldDefinitions(ir, diagnostics)
		Local ordinaryDeclarations:TMap = New TMap
		Local ordinaryDeclarationText:String
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			ordinaryDeclarationText :+ TGenericCDeclarations.EmitReferencedCallDeclarations(staticField.initializer, ir, ordinaryDeclarations, diagnostics)
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			ordinaryDeclarationText :+ TGenericCDeclarations.EmitReferencedCallDeclarations(constructor.body, ir, ordinaryDeclarations, diagnostics)
		Next
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			ordinaryDeclarationText :+ TGenericCDeclarations.EmitReferencedCallDeclarations(irMethod.body, ir, ordinaryDeclarations, diagnostics)
		Next
		If ordinaryDeclarationText.length Then result :+ ordinaryDeclarationText + "~n"
		result :+ EmitGenericDataSupport(ir, diagnostics)
		result :+ EmitStructConstructorHelper(ir, Null, diagnostics, abiName + "_New_ObjectNew")
		If ir.constructors.length Then
			For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
				result :+ TGenericCRoutines.EmitLocalRoutineSupport(constructor, constructor.body, ir, diagnostics)
				result :+ EmitStructConstructorHelper(ir, constructor, diagnostics)
			Next
		Else
			result :+ "struct " + abiName + " " + abiName + "_New(void) { return " + abiName + "_New_ObjectNew(); }~n~n"
		End If
		result :+ "void bbStructElementInit_" + abiName + "(void *bmx_value) {~n"
		result :+ "    *((struct " + abiName + " *)bmx_value) = " + abiName + "_New_ObjectNew();~n"
		result :+ "}~n~n"
		result :+ "BBArray *bbArrayNew1DStruct_" + abiName + "(int length) {~n"
		result :+ "    return bbArrayNew1DStruct(~q@" + TGenericCTypes.SpecializationDisplayName(ir.specialization) + "~q, length, sizeof(struct " + abiName + "), bbStructElementInit_" + abiName + ");~n"
		result :+ "}~n~n"
		result :+ "BBArray *bbArraySliceStruct_" + abiName + "(BBArray *inarr, int beg, int end) {~n"
		result :+ "    return bbArraySliceStruct(~q@" + TGenericCTypes.SpecializationDisplayName(ir.specialization) + "~q, inarr, beg, end, sizeof(struct " + abiName + "), bbStructElementInit_" + abiName + ");~n"
		result :+ "}~n~n"
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			result :+ TGenericCRoutines.EmitLocalRoutineSupport(irMethod, irMethod.body, ir, diagnostics)
			Local parameters:String
			If Not irMethod.isStatic Then parameters = "struct " + abiName + " *self"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				If parameters.length Then parameters :+ ", "
				parameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			If Not parameters.length Then parameters = "void"
			result :+ TGenericCStatements.EmitGenericGdbLineDirective(irMethod.source, ir, "") + TGenericCTypes.CFunctionDeclaration(irMethod.returnType, irMethod.abiName, parameters, ir) + " {~n"
			If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result :+ "    " + TGenericCDeclarations.ThreadInitializationName(ir) + "();~n"
			If Not irMethod.isStatic Then result :+ "    (void)self;~n"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				result :+ "    (void)" + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n"
			Next
			result :+ TGenericCStatements.EmitBody(irMethod.body, ir, irMethod, diagnostics)
			result :+ "}~n~n"
		Next
		result :+ TGenericCDebug.EmitGenericCoverageCatalog(ir)
		result :+ TGenericCDebug.EmitGenericCoverageRegistration(ir)
		result :+ TGenericCReflection.EmitStructReflectionSupport(ir, diagnostics)
		Return result
	End Function

	Function EmitEmbeddedStructImplementationUnit:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, declarationText:String = "")
		Local abiName:String = ir.specialization.readableAbiName
		Local result:String = TGenericCDeclarations.UnitPreamble(ir, True)
		If Not declarationText.length Then declarationText = TGenericCDeclarations.EmitStructDeclarations(ir, diagnostics)
		result :+ declarationText + "~n"
		result :+ TGenericCRoutines.EmitStructComparisons(ir)
		Local ordinaryDeclarations:TMap = New TMap
		Local ordinaryDeclarationText:String
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			ordinaryDeclarationText :+ TGenericCDeclarations.EmitReferencedCallDeclarations(genericField.initializer, ir, ordinaryDeclarations, diagnostics)
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			ordinaryDeclarationText :+ TGenericCDeclarations.EmitReferencedCallDeclarations(constructor.body, ir, ordinaryDeclarations, diagnostics)
		Next
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			ordinaryDeclarationText :+ TGenericCDeclarations.EmitReferencedCallDeclarations(genericMethod.body, ir, ordinaryDeclarations, diagnostics)
		Next
		If ordinaryDeclarationText.length Then result :+ ordinaryDeclarationText + "~n"
		result :+ TGenericCReflection.EmitEmbeddedGenericStructDescriptor(ir)
		result :+ EmitStructConstructorHelper(ir, Null, diagnostics, abiName + "_New_ObjectNew")
		If ir.constructors.length Then
			For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
				result :+ TGenericCClosures.EmitRoutineGlobalStorage(constructor.body, ir, diagnostics, New TMap)
				result :+ EmitStructConstructorHelper(ir, constructor, diagnostics)
			Next
		Else
			result :+ "struct " + abiName + " " + abiName + "_New(void) { return " + abiName + "_New_ObjectNew(); }~n~n"
		End If
		result :+ "void bbStructElementInit_" + abiName + "(void *bmx_value) {~n"
		result :+ "    *((struct " + abiName + " *)bmx_value) = " + abiName + "_New_ObjectNew();~n"
		result :+ "}~n~n"
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			result :+ TGenericCClosures.EmitRoutineGlobalStorage(irMethod.body, ir, diagnostics, New TMap)
			Local parameters:String
			If Not irMethod.isStatic Then parameters = "struct " + abiName + " *self"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				If parameters.length Then parameters :+ ", "
				parameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			If Not parameters.length Then parameters = "void"
			result :+ TGenericCTypes.CFunctionDeclaration(irMethod.returnType, irMethod.abiName, parameters, ir) + " {~n"
			If Not irMethod.isStatic Then result :+ "    (void)self;~n"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				result :+ "    (void)" + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n"
			Next
			result :+ TGenericCStatements.EmitBody(irMethod.body, ir, irMethod, diagnostics)
			result :+ "}~n~n"
		Next
		' Registration remains part of the published specialization ABI. Embedded has
		' no desktop reflection registry, so this tier intentionally has no work.
		result :+ "void " + abiName + "_register(void) {}~n"
		Return result
	End Function

	Function EmitStructConstructorHelper:String(ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, helperNameOverride:String = "")
		If TGenericCTypes.EmbeddedTarget(ir) Then Return EmitEmbeddedStructConstructorHelper(ir, constructor, diagnostics, helperNameOverride)
		Local abiName:String = ir.specialization.readableAbiName
		Local helperName:String = abiName + "_New"
		If constructor Then helperName = constructor.abiName
		If helperNameOverride.length Then helperName = helperNameOverride
		Local result:String = "struct " + abiName + " " + helperName + "(" + TGenericCDeclarations.StructConstructorParameters(constructor, ir, True) + ") {~n"
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result :+ "    " + TGenericCDeclarations.ThreadInitializationName(ir) + "();~n"
		If constructor And constructor.delegatedConstructor Then
			result :+ "    struct " + abiName + " bmx_value = " + constructor.delegatedConstructor.abiName + "("
			For Local index:Int = 0 Until constructor.delegationArguments.length
				If index Then result :+ ", "
				result :+ EmitStructConstructorCallArgument(constructor.delegationArguments[index], constructor.delegatedConstructor.parameters[index], ir, constructor, diagnostics)
			Next
			result :+ ");~n"
		Else
			result :+ "    struct " + abiName + " bmx_value = {0};~n"
			For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
				If irField.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
					Local fieldStruct:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(irField.semanticType.elementType, ir)
					Local fieldInitializer:String
					If fieldStruct And fieldStruct.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then
						fieldInitializer = fieldStruct.readableAbiName + "_New_ObjectNew()"
					Else If irField.semanticType.elementType.runtimeKind = TEMPLATE_RUNTIME_STRUCT And irField.semanticType.elementType.runtimeAbiName.length Then
						fieldInitializer = irField.semanticType.elementType.runtimeAbiName + "_New_ObjectNew()"
					Else If TGenericCTypes.ManagedReferenceType(irField.semanticType.elementType, ir) Then
						fieldInitializer = TGenericCTypes.DefaultValue(irField.semanticType.elementType, ir)
					End If
					If fieldInitializer.length Then
						Local fieldIndex:String = "bmx_" + TCompilerAbiNamer.Sanitize(irField.abiName) + "_index"
						result :+ "    for (BBUINT " + fieldIndex + " = 0; " + fieldIndex + " < (BBUINT)" + irField.semanticType.staticArrayLength + "; ++" + fieldIndex + ") bmx_value." + irField.abiName + "[" + fieldIndex + "] = " + fieldInitializer + ";~n"
					End If
				Else
					result :+ "    bmx_value." + irField.abiName + " = " + TGenericCReflection.FieldInitializerValue(irField, ir, diagnostics) + ";~n"
				End If
			Next
		End If
		If constructor Then
			For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
				result :+ "    (void)" + TGenericCDeclarations.StructConstructorParameterName(parameter.name) + ";~n"
			Next
			result :+ EmitConstructorBody(constructor.body, ir, constructor, diagnostics)
		End If
		result :+ "    return bmx_value;~n"
		result :+ "}~n~n"
		Return result
	End Function

	Function EmitEmbeddedStructConstructorHelper:String(ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, helperNameOverride:String = "")
		Local abiName:String = ir.specialization.readableAbiName
		Local helperName:String = abiName + "_New"
		If constructor Then helperName = constructor.abiName
		If helperNameOverride.length Then helperName = helperNameOverride
		Local result:String = "struct " + abiName + " " + helperName + "(" + TGenericCDeclarations.StructConstructorParameters(constructor, ir, True) + ") {~n"
		result :+ "    struct " + abiName + " bmx_value = {0};~n"
		result :+ "    struct " + abiName + " *self = &bmx_value;~n"
		result :+ "    (void)self;~n"
		' Install valid sentinels before publishing the in-progress value to the
		' collector. Field initializers may allocate after the frame is active.
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			If TGenericCTypes.ManagedReferenceType(genericField.semanticType, ir) Then result :+ "    bmx_value." + genericField.abiName + " = " + TGenericCTypes.DefaultValue(genericField.semanticType, ir) + ";~n"
		Next
		result :+ TGenericCDebug.EmitEmbeddedGenericRootFrameSetup(ir, constructor, New TGenericTemplateNode[0], New TMap, "    ", "&bmx_value")
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			result :+ "    bmx_value." + genericField.abiName + " = " + TGenericCReflection.FieldInitializerValue(genericField, ir, diagnostics) + ";~n"
		Next
		If constructor Then
			For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
				result :+ "    (void)" + TGenericCDeclarations.StructConstructorParameterName(parameter.name) + ";~n"
			Next
			result :+ EmitConstructorBody(constructor.body, ir, constructor, diagnostics)
		End If
		result :+ TGenericCDebug.EmitEmbeddedGenericRootFrameLeave(ir, "    ")
		result :+ "    return bmx_value;~n"
		result :+ "}~n~n"
		Return result
	End Function

	Function EmitStaticFieldDefinitions:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Then Return ""
		Local result:String
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If staticField.declaringSpecialization And staticField.declaringSpecialization <> ir.specialization Then Continue
			Local declaration:String = TGenericCTypes.CStorageDeclaration(staticField.semanticType, staticField.abiName, ir)
			If Not declaration.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3022", TBccMessages.GenericStaticMemberCAbiStorageDeclaration(staticField.name))]
				Continue
			End If
			Local threadedPrefix:String
			If staticField.isThreadedGlobal Then threadedPrefix = "BBThreadLocal "
			result :+ threadedPrefix + declaration + ";~n"
		Next
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result :+ "static BBThreadLocal BBINT " + TGenericCReflection.ThreadInitializationFlagName(ir) + ";~n"
		If result.length Then result :+ "~n"
		Return result
	End Function

	Function EmitConstructorBody:String(body:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not body Or body.kind <> TEMPLATE_NODE_BLOCK Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3023", TBccMessages.GenericStructConstructorBodyNotBoundTemplateBlock())]
			Return ""
		End If
		Local temporaries:TMap = New TMap
		Local result:String = TGenericCStatements.EmitArrayLiteralTemporaryDeclarations(body, temporaries, ir, "    ")
		For Local child:TGenericTemplateNode = EachIn body.children
			If child.kind = TEMPLATE_NODE_CONSTRUCTOR_DELEGATION Then Continue
			If child.kind = TEMPLATE_NODE_ASSIGNMENT And child.children.length = 2 And child.valueText = "=" Then
				If child.children[0].kind <> TEMPLATE_NODE_MEMBER Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3029", TBccMessages.GenericStructConstructorAssignmentTargetBeDirectField())]
					Continue
				End If
				result :+ "    " + EmitConstructorExpression(child.children[0], ir, constructor, diagnostics) + " = " + EmitConstructorExpression(child.children[1], ir, constructor, diagnostics) + ";~n"
			Else
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3029", TBccMessages.GenericStructConstructorContainsUnsupportedBoundNodeKind(child.kind))]
			End If
		Next
		Return result
	End Function

	Function EmitConstructorExpression:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not node Then Return "0"
		If node.kind = TEMPLATE_NODE_NAME Then
			For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
				If parameter.name.ToLower() = node.valueText.ToLower() Then
					Local result:String = TGenericCDeclarations.StructConstructorParameterName(parameter.name)
					If parameter.passingMode = PARAMETER_PASS_VAR Then Return "(*" + result + ")"
					Return result
				End If
			Next
		End If
		If node.kind = TEMPLATE_NODE_MEMBER Then
			For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
				If irField.name.ToLower() = node.valueText.ToLower() Then Return "bmx_value." + irField.abiName
			Next
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3025", TBccMessages.GenericStructConstructorRefersUnknownField(node.valueText))]
			Return "0"
		End If
		Return TGenericCExpressions.EmitExpression(node, ir, constructor, diagnostics)
	End Function

	Function EmitStructConstructorCallArgument:String(argument:TGenericTemplateNode, parameter:TGenericTemplateValueParameter, ir:TCompilerGenericSpecializationIr, constructor:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not parameter Or parameter.passingMode = PARAMETER_PASS_VALUE Then Return EmitConstructorExpression(argument, ir, constructor, diagnostics)
		If parameter.passingMode <> PARAMETER_PASS_VAR Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3070", TBccMessages.GenericStructConstructorCallParameterUnknownPassingMode())]
			Return "0"
		End If
		If argument And argument.kind = TEMPLATE_NODE_CONVERSION And argument.children.length = 1 Then
			Local operand:TGenericTemplateNode = argument.children[0]
			If argument.valueText = CONVERSION_POINTER_TO_VAR_REFERENCE And operand.kind = TEMPLATE_NODE_NAME Then
				Return TGenericCDeclarations.StructConstructorParameterName(operand.valueText)
			End If
			If argument.valueText = CONVERSION_VAR_REFERENCE Then Return "(&(" + EmitConstructorExpression(operand, ir, constructor, diagnostics) + "))"
		End If
		diagnostics :+ [TCompilerDiagnostic.Create("BMXC3070", TBccMessages.GenericStructConstructorVarArgumentRequiresRetainedAddressableReferenceConversion())]
		Return "0"
	End Function

	Function EmitOwnedInterfaceTable:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local abiName:String = ir.specialization.readableAbiName
		Local vdefName:String = abiName + "_interface_vdef"
		Local result:String
		For Local runtimeInterface:TTemplateTypeReference = EachIn ir.implementedRuntimeInterfaces
			result :+ "extern const struct BBInterface " + runtimeInterface.runtimeAbiName + "_ifc;~n"
		Next
		For Local index:Int = 0 Until ir.implementedRuntimeInterfaces.length
			Local runtimeInterface:TTemplateTypeReference = ir.implementedRuntimeInterfaces[index]
			Local reference:TGenericTemplateInheritanceReference = TCompilerGenericSpecializationLowerer.RuntimeInterfaceReferenceForAbi(ir.specialization, runtimeInterface.runtimeAbiName)
			result :+ "struct " + vdefName + "_runtime_methods_" + index + " { "
			If reference And reference.runtimeInterfaceSlots.length Then
				For Local slotIndex:Int = 0 Until reference.runtimeInterfaceSlots.length
					Local slot:TGenericTemplateMember = reference.runtimeInterfaceSlots[slotIndex]
					Local parameters:String = "BBOBJECT"
					For Local parameter:TGenericTemplateValueParameter = EachIn slot.parameters
						parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
					Next
					result :+ TGenericCTypes.CFunctionPointerDeclaration(slot.semanticType, "slot_" + slotIndex, parameters, ir) + "; "
				Next
			Else
				result :+ "void *reserved; "
			End If
			result :+ "};~n"
		Next
		result :+ "struct " + vdefName + " {~n"
		For Local index:Int = 0 Until ir.implementedInterfaces.length
			Local interfaceNode:TGenericSpecializationNode = ir.implementedInterfaces[index]
			result :+ "    struct " + interfaceNode.readableAbiName + "_methods interface_" + index + ";~n"
		Next
		For Local index:Int = 0 Until ir.implementedRuntimeInterfaces.length
			Local runtimeInterface:TTemplateTypeReference = ir.implementedRuntimeInterfaces[index]
			result :+ "    struct " + vdefName + "_runtime_methods_" + index + " runtime_interface_" + index + ";~n"
		Next
		result :+ "};~n"
		result :+ "static struct BBInterfaceOffsets " + abiName + "_interface_offsets[] = {~n"
		For Local index:Int = 0 Until ir.implementedInterfaces.length
			Local interfaceNode:TGenericSpecializationNode = ir.implementedInterfaces[index]
			result :+ "    { (BBINTERFACE)&" + interfaceNode.readableAbiName + "_ifc, offsetof(struct " + vdefName + ", interface_" + index + ") },~n"
		Next
		For Local index:Int = 0 Until ir.implementedRuntimeInterfaces.length
			Local runtimeInterface:TTemplateTypeReference = ir.implementedRuntimeInterfaces[index]
			result :+ "    { (BBINTERFACE)&" + runtimeInterface.runtimeAbiName + "_ifc, offsetof(struct " + vdefName + ", runtime_interface_" + index + ") },~n"
		Next
		result :+ "};~n"
		result :+ "static struct " + vdefName + " " + abiName + "_interface_vtable = {~n"
		For Local interfaceNode:TGenericSpecializationNode = EachIn ir.implementedInterfaces
			Local requirements:TCompilerGenericMethodIr[] = TCompilerGenericSpecializationLowerer.EffectiveInterfaceMethods(interfaceNode, ir, diagnostics)
			result :+ "    { "
			If Not requirements.length Then result :+ "0"
			For Local index:Int = 0 Until requirements.length
				If index Then result :+ ", "
				Local requirement:TCompilerGenericMethodIr = requirements[index]
				Local implementation:TCompilerGenericMethodIr
				For Local candidate:TCompilerGenericMethodIr = EachIn ir.methods
					If TCompilerGenericSpecializationLowerer.ImplementationMatchesRequirement(candidate, requirement, ir) Then implementation = candidate; Exit
				Next
				If implementation Then
					Local parameters:String = "BBOBJECT"
					For Local parameter:TGenericTemplateValueParameter = EachIn requirement.parameters
						parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
					Next
					result :+ "(" + TGenericCTypes.CFunctionPointerDeclaration(requirement.returnType, "", parameters, ir) + ")" + implementation.abiName
				Else If requirement.interfaceMethodKind = TEMPLATE_INTERFACE_METHOD_DEFAULT Then
					Local parameters:String = "BBOBJECT"
					For Local parameter:TGenericTemplateValueParameter = EachIn requirement.parameters
						parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
					Next
					result :+ "(" + TGenericCTypes.CFunctionPointerDeclaration(requirement.returnType, "", parameters, ir) + ")" + requirement.abiName
				Else
					result :+ "0"
				End If
			Next
			result :+ " },~n"
		Next
		For Local runtimeInterface:TTemplateTypeReference = EachIn ir.implementedRuntimeInterfaces
			Local reference:TGenericTemplateInheritanceReference = TCompilerGenericSpecializationLowerer.RuntimeInterfaceReferenceForAbi(ir.specialization, runtimeInterface.runtimeAbiName)
			If reference And reference.runtimeInterfaceSlots.length Then
				result :+ "    { "
				For Local slotIndex:Int = 0 Until reference.runtimeInterfaceSlots.length
					If slotIndex Then result :+ ", "
					Local slot:TGenericTemplateMember = reference.runtimeInterfaceSlots[slotIndex]
					Local requirement:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
					requirement.name = slot.name
					requirement.returnType = slot.semanticType
					requirement.parameters = slot.parameters
					Local implementation:TCompilerGenericMethodIr
					For Local candidate:TCompilerGenericMethodIr = EachIn ir.methods
						If TCompilerGenericSpecializationLowerer.ImplementationMatchesRequirement(candidate, requirement, ir) Then implementation = candidate; Exit
					Next
					Local parameters:String = "BBOBJECT"
					For Local parameter:TGenericTemplateValueParameter = EachIn slot.parameters
						parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
					Next
					Local castType:String = TGenericCTypes.CFunctionPointerDeclaration(slot.semanticType, "", parameters, ir)
					If implementation Then
						result :+ "(" + castType + ")" + implementation.abiName
					Else If slot.interfaceMethodKind = TEMPLATE_INTERFACE_METHOD_DEFAULT And slot.linkageName.length Then
						result :+ "(" + castType + ")" + slot.linkageName
					Else
						result :+ "0"
					End If
				Next
				result :+ " },~n"
			Else If runtimeInterface.runtimeAbiName.ToLower() = "brl_blitz_icloseable" Then
				Local implementation:TCompilerGenericMethodIr
				For Local candidate:TCompilerGenericMethodIr = EachIn ir.methods
					If candidate.name.ToLower() = "close" And candidate.parameters.length = 0 Then implementation = candidate; Exit
				Next
				If implementation Then
					result :+ "    { (void (*)(BBOBJECT))" + implementation.abiName + " },~n"
				Else
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericTypeNotImplementIcloseableClose(ir.specialization.artifact.identity.qualifiedName))]
					result :+ "    { 0 },~n"
				End If
			Else
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericTypeRuntimeInterfaceTableEmissionNotImplemented(runtimeInterface.runtimeAbiName))]
				result :+ "    { 0 },~n"
			End If
		Next
		result :+ "};~n"
		result :+ "static struct BBInterfaceTable " + abiName + "_itable = { " + abiName + "_interface_offsets, &" + abiName + "_interface_vtable, " + (ir.implementedInterfaces.length + ir.implementedRuntimeInterfaces.length) + " };~n~n"
		Return result
	End Function

	Function EmitInterfaceImplementationUnit:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, declarationText:String = "")
		If TGenericCTypes.EmbeddedTarget(ir) Then Return EmitEmbeddedInterfaceImplementationUnit(ir, diagnostics, declarationText)
		Local abiName:String = ir.specialization.readableAbiName
		Local result:String = TGenericCDeclarations.UnitPreamble(ir)
		' Closed Interface signatures can mention application-local ordinary Types.
		' Give those tags file scope before the method table and inline call helpers;
		' otherwise C gives a tag first seen in a parameter list prototype scope.
		Local runtimeDeclarationText:String = TGenericCRoutines.EmitOrdinaryRuntimeTypeDeclarationsForMembers(ir, diagnostics)
		If runtimeDeclarationText.length Then result :+ runtimeDeclarationText + "~n"
		If Not declarationText.length Then declarationText = TGenericCDeclarations.EmitInterfaceDeclarations(ir, diagnostics)
		result :+ declarationText + "~n"
		For Local parent:TGenericSpecializationNode = EachIn ir.inheritedInterfaces
			result :+ TGenericCDeclarations.EmitReferencedInterfaceDeclarations(parent, ir, diagnostics) + "~n"
		Next
		Local ordinaryDeclarations:TMap = New TMap
		Local ordinaryDeclarationText:String
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If irMethod.interfaceMethodKind = TEMPLATE_INTERFACE_METHOD_DEFAULT And irMethod.declaringSpecialization = ir.specialization Then ordinaryDeclarationText :+ TGenericCDeclarations.EmitReferencedCallDeclarations(irMethod.body, ir, ordinaryDeclarations, diagnostics)
		Next
		If ordinaryDeclarationText.length Then result :+ ordinaryDeclarationText + "~n"
		result :+ EmitGenericDataSupport(ir, diagnostics)
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If irMethod.interfaceMethodKind <> TEMPLATE_INTERFACE_METHOD_DEFAULT Or irMethod.declaringSpecialization <> ir.specialization Then Continue
			result :+ TGenericCRoutines.EmitLocalRoutineSupport(irMethod, irMethod.body, ir, diagnostics)
			Local parameters:String = "BBOBJECT self"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			result :+ TGenericCStatements.EmitGenericGdbLineDirective(irMethod.source, ir, "") + TGenericCTypes.CFunctionDeclaration(irMethod.returnType, irMethod.abiName, parameters, ir) + " {~n    (void)self;~n"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				result :+ "    (void)" + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n"
			Next
			result :+ TGenericCStatements.EmitBody(irMethod.body, ir, irMethod, diagnostics)
			result :+ "}~n~n"
		Next
		For Local parent:TGenericSpecializationNode = EachIn ir.inheritedInterfaces
			result :+ "void " + parent.readableAbiName + "_register(void);~n"
		Next
		If ir.inheritedInterfaces.length Then result :+ "~n"
		result :+ TGenericCDebug.EmitGenericCoverageCatalog(ir)
		result :+ TGenericCDebug.EmitGenericCoverageRegistration(ir)
		result :+ "static struct {~n"
		result :+ "    unsigned int kind;~n"
		result :+ "    const char *name;~n"
		result :+ "    BBDebugDecl decls[1];~n"
		result :+ "} " + abiName + "_ifc_debug_scope = {~n"
		result :+ "    BBDEBUGSCOPE_USERTYPE, ~q" + TGenericCTypes.SpecializationDisplayName(ir.specialization) + "~q,~n"
		result :+ "    {{ BBDEBUGDECL_END, 0, 0, .var_address = 0, .reflection_wrapper = 0 }}~n"
		result :+ "};~n"
		result :+ "static BBClass " + abiName + "_ifc_class = {~n"
		result :+ "    .super = &bbObjectClass, .free = bbObjectFree, .debug_scope = (BBDebugScope *)&" + abiName + "_ifc_debug_scope, .instance_size = sizeof(BBObject),~n"
		result :+ "    .ctor = bbObjectCtor, .dtor = bbObjectDtor, .ToString = bbObjectToString, .Compare = bbObjectCompare,~n"
		result :+ "    .SendMessage = bbObjectSendMessage, .HashCode = bbObjectHashCode, .Equals = bbObjectEquals, .fields_offset = sizeof(void *)~n};~n"
		result :+ "const struct BBInterface " + abiName + "_ifc = { &" + abiName + "_ifc_class, ~q" + ir.specialization.artifact.identity.qualifiedName + "~q };~n~n"
		result :+ "void " + abiName + "_register(void) {~n"
		result :+ "    static int registered = 0;~n"
		result :+ "    if (!registered) {~n"
		result :+ "        registered = 1;~n"
		For Local parent:TGenericSpecializationNode = EachIn ir.inheritedInterfaces
			result :+ "        " + parent.readableAbiName + "_register();~n"
		Next
		result :+ "        bbObjectRegisterInterface((BBInterface *)&" + abiName + "_ifc);~n"
		result :+ "    }~n"
		result :+ "}~n"
		Return result
	End Function

	Function EmitEmbeddedInterfaceImplementationUnit:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, declarationText:String = "")
		Local abiName:String = ir.specialization.readableAbiName
		Local result:String = TGenericCDeclarations.UnitPreamble(ir)
		If Not declarationText.length Then declarationText = TGenericCDeclarations.EmitEmbeddedInterfaceDeclarations(ir, diagnostics)
		result :+ declarationText + "~n"
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If genericMethod.interfaceMethodKind <> TEMPLATE_INTERFACE_METHOD_DEFAULT Or genericMethod.declaringSpecialization <> ir.specialization Then Continue
			result :+ TGenericCClosures.EmitRoutineGlobalStorage(genericMethod.body, ir, diagnostics, New TMap)
			Local parameters:String = "BMXEmbeddedObject *self"
			For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
				parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			result :+ TGenericCTypes.CFunctionDeclaration(genericMethod.returnType, genericMethod.abiName, parameters, ir) + " {~n    (void)self;~n"
			For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
				result :+ "    (void)" + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n"
			Next
			result :+ TGenericCStatements.EmitBody(genericMethod.body, ir, genericMethod, diagnostics) + "}~n~n"
		Next
		result :+ "const BMXEmbeddedInterfaceDescriptor " + abiName + "_ifc = { " + TGenericCTypes.CQuoted(TGenericCTypes.SpecializationDisplayName(ir.specialization)) + ", " + TGenericCTypes.CQuoted(abiName) + " };~n"
		result :+ "void " + abiName + "_register(void) {}~n"
		Return result
	End Function

	Function HasManagedFields:Int(ir:TCompilerGenericSpecializationIr)
		For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
			If irField.semanticType And irField.semanticType.kind = TEMPLATE_TYPE_ARRAY Then Return True
			If irField.semanticType And irField.semanticType.kind = TEMPLATE_TYPE_NAMED Then
				If irField.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS Or irField.semanticType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Or TCompilerGenericSpecializationLowerer.ReferencedSpecialization(irField.semanticType, ir) Then Return True
			End If
			If irField.semanticType And irField.semanticType.kind = TEMPLATE_TYPE_BUILTIN Then
				Local name:String = irField.semanticType.symbolName.ToLower()
				If name = "string" Or name = "object" Then Return True
			End If
		Next
		Return False
	End Function

	Function EmitGenericDataSupport:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local definitions:TGenericTemplateNode[] = TGenericCDebug.GenericDataDefinitions(ir)
		If Not definitions.length Then Return ""
		Local itemCount:Int
		For Local definition:TGenericTemplateNode = EachIn definitions
			itemCount :+ definition.children.length
		Next
		Local prefix:String = ir.specialization.readableAbiName + "_data"
		Local storageCount:Int = itemCount
		If storageCount < 1 Then storageCount = 1
		Local result:String = "static struct bbDataDef " + prefix + "_items[" + storageCount + "];~n"
		result :+ "static struct bbDataDef *" + prefix + "_offset = " + prefix + "_items;~n"
		result :+ "static const BBSIZET " + prefix + "_count = " + itemCount + ";~n"
		result :+ "static void " + prefix + "_ensure(void) {~n"
		result :+ "    static volatile int initialization_state = 0;~n"
		result :+ "    if (!bbAtomicCAS(&initialization_state, 0, 1)) {~n"
		result :+ "        while (!bbAtomicCAS(&initialization_state, 2, 2)) {}~n"
		result :+ "        return;~n"
		result :+ "    }~n"
		result :+ "    GC_add_roots(" + prefix + "_items, " + prefix + "_items + " + storageCount + ");~n"
		Local itemIndex:Int
		For Local definition:TGenericTemplateNode = EachIn definitions
			For Local value:TGenericTemplateNode = EachIn definition.children
				Local typeName:String = GenericDataValueTypeName(value.semanticType)
				Local tag:String = GenericDataTypeTag(typeName)
				Local unionField:String = GenericDataUnionField(typeName)
				If Not tag.length Or Not unionField.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericDefdataValueTypeRuntimeRepresentation(typeName))]
					Continue
				End If
				result :+ "    " + prefix + "_items[" + itemIndex + "].type = (char *)~q" + tag + "~q;~n"
				result :+ "    " + prefix + "_items[" + itemIndex + "]." + unionField + " = " + TGenericCExpressions.EmitExpression(value, ir, Null, diagnostics, New TMap) + ";~n"
				itemIndex :+ 1
			Next
		Next
		result :+ "    bbAtomicCAS(&initialization_state, 1, 2);~n"
		result :+ "}~n~n"
		Return result
	End Function

	Function GenericDataValueTypeName:String(value:TTemplateTypeReference)
		If Not value Then Return ""
		If value.kind = TEMPLATE_TYPE_BUILTIN Then Return value.symbolName.ToLower()
		If value.kind = TEMPLATE_TYPE_NAMED And value.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return value.runtimeValueType.ToLower()
		Return ""
	End Function

	Function GenericDataTypeTag:String(value:String)
		Select value
			Case "byte" Return "b"
			Case "short" Return "s"
			Case "int" Return "i"
			Case "uint" Return "u"
			Case "long" Return "l"
			Case "ulong" Return "y"
			Case "size_t" Return "z"
			Case "longint" Return "v"
			Case "ulongint" Return "e"
			Case "float" Return "f"
			Case "double" Return "d"
			Case "string" Return "$"
		End Select
		Return ""
	End Function

	Function GenericDataUnionField:String(value:String)
		Select value
			Case "byte" Return "b"
			Case "short" Return "s"
			Case "int" Return "i"
			Case "uint" Return "u"
			Case "long" Return "l"
			Case "ulong" Return "y"
			Case "size_t" Return "z"
			Case "longint" Return "v"
			Case "ulongint" Return "e"
			Case "float" Return "f"
			Case "double" Return "d"
			Case "string" Return "t"
		End Select
		Return ""
	End Function
End Type
