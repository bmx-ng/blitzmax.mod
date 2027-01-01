' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"
Import "generic_c_types.bmx"
Import "generic_c_closures.bmx"

Type TGenericCDeclarations
	Function EmbeddedScalarType:Int(value:TTemplateTypeReference)
		If Not value Then Return True
		If value.kind = TEMPLATE_TYPE_POINTER Then Return value.elementType <> Null
		If value.kind <> TEMPLATE_TYPE_BUILTIN Then Return False
		Select value.symbolName.ToLower()
			Case "void", "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t", "float", "double"
				Return True
		End Select
		Return False
	End Function

	Function EmbeddedScalarNode:Int(node:TGenericTemplateNode)
		If Not node Then Return True
		If node.kind = TEMPLATE_NODE_ASSERT Then
			If node.children.length < 1 Or node.children.length > 2 Or Not EmbeddedScalarNode(node.children[0]) Then Return False
			If node.children.length = 1 Then Return True
			Return TGenericCTypes.StringTemplateType(node.children[1].semanticType) And EmbeddedTypeNode(node.children[1])
		End If
		' SizeOf/AlignOf return a scalar even when their compile-time type operand
		' is a Struct, managed reference, or pointer. The operand is never emitted
		' as a runtime value, so validate its ABI directly instead of applying the
		' scalar-expression restriction recursively.
		If node.kind = TEMPLATE_NODE_OPERATOR And node.identity = "type-measure" Then
			Return node.semanticType And EmbeddedScalarType(node.semanticType) And node.children.length = 1 And EmbeddedTypeValueType(node.children[0].semanticType)
		End If
		If node.semanticType And Not EmbeddedScalarType(node.semanticType) Then Return False
		For Local child:TGenericTemplateNode = EachIn node.children
			If Not EmbeddedScalarNode(child) Then Return False
		Next
		Return True
	End Function

	Function EmbeddedRoutineValueType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If EmbeddedScalarType(value) Or TGenericCTypes.StringTemplateType(value) Then Return True
		If Not value Then Return False
		If value.kind = TEMPLATE_TYPE_ARRAY Then Return TCompilerGenericSpecializationLowerer.SupportedManagedArrayType(value, ir)
		If value.kind = TEMPLATE_TYPE_BUILTIN Then Return value.symbolName.ToLower() = "object"
		If value.kind = TEMPLATE_TYPE_NAMED And (value.runtimeKind = TEMPLATE_RUNTIME_CLASS Or value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE) Then Return EmbeddedTypeValueType(value, ir)
		Return False
	End Function

	Function EmbeddedRoutineNode:Int(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr)
		If Not node Then Return True
		Local structOperand:Int = TGenericCTypes.StructNullOperand(node)
		If structOperand >= 0 Then Return EmbeddedRoutineNode(node.children[structOperand], ir)
		If node.kind = TEMPLATE_NODE_OPERATOR And node.identity = "type-measure" Then Return EmbeddedScalarNode(node)
		If node.semanticType And Not EmbeddedRoutineValueType(node.semanticType, ir) Then Return False
		For Local child:TGenericTemplateNode = EachIn node.children
			If Not EmbeddedRoutineNode(child, ir) Then Return False
		Next
		Return True
	End Function

	Function EmbeddedStructValueType:Int(value:TTemplateTypeReference)
		If EmbeddedScalarType(value) Then Return True
		Return value And value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = "string"
	End Function

	Function EmbeddedStringConcatOperandAllocates:Int(node:TGenericTemplateNode)
		If Not node Then Return False
		If TGenericSpecializationSupport.ScalarNumericType(node.semanticType) Then Return True
		Select node.kind
			Case TEMPLATE_NODE_CALL, TEMPLATE_NODE_NEW, TEMPLATE_NODE_ARRAY_SLICE, TEMPLATE_NODE_CONVERSION
				Return True
			Case TEMPLATE_NODE_LITERAL, TEMPLATE_NODE_OPERATOR
				If TGenericCTypes.StringTemplateType(node.semanticType) Then Return True
		End Select
		For Local child:TGenericTemplateNode = EachIn node.children
			If EmbeddedStringConcatOperandAllocates(child) Then Return True
		Next
		Return False
	End Function

	Function EmbeddedStructStableCallArgument:Int(node:TGenericTemplateNode)
		If Not node Then Return False
		Select node.kind
			Case TEMPLATE_NODE_NAME, TEMPLATE_NODE_SELF
				Return True
			Case TEMPLATE_NODE_LITERAL
				Return Not TGenericCTypes.StringTemplateType(node.semanticType)
			Case TEMPLATE_NODE_MEMBER
				If node.identity = "ordinary-field-getter" Then Return False
				For Local child:TGenericTemplateNode = EachIn node.children
					If Not EmbeddedStructStableCallArgument(child) Then Return False
				Next
				Return True
		End Select
		Return False
	End Function

	Function EmbeddedStructCallRequiresSequence:Int(node:TGenericTemplateNode)
		If Not node Or node.kind <> TEMPLATE_NODE_CALL Or node.children.length <= 2 Then Return False
		For Local index:Int = 1 Until node.children.length
			If Not EmbeddedStructStableCallArgument(node.children[index]) Then Return True
		Next
		Return False
	End Function

	Function EmbeddedStructNode:Int(node:TGenericTemplateNode)
		If Not node Then Return True
		Local structOperand:Int = TGenericCTypes.StructNullOperand(node)
		If structOperand >= 0 Then Return EmbeddedStructNode(node.children[structOperand])
		' Self is represented with the closed Struct type, while member nodes carry
		' the transported field value type. The receiver itself is stack storage,
		' not a managed value admitted to the specialization body.
		If node.kind <> TEMPLATE_NODE_SELF And node.semanticType And Not EmbeddedStructValueType(node.semanticType) Then Return False
		' This rooted tier still excludes operations whose Embedded lowering is not
		' implemented here. String literals and operators may allocate because the
		' constructor and methods own precise frames for Self and managed values.
		Select node.kind
			Case TEMPLATE_NODE_NEW, TEMPLATE_NODE_THROW, TEMPLATE_NODE_CONSTRUCTOR_DELEGATION, TEMPLATE_NODE_ARRAY_LENGTH, TEMPLATE_NODE_ARRAY_ELEMENT, TEMPLATE_NODE_ARRAY_SLICE, TEMPLATE_NODE_ASSERT, TEMPLATE_NODE_ARRAY_LITERAL, TEMPLATE_NODE_TRY, TEMPLATE_NODE_USING, TEMPLATE_NODE_DATA, TEMPLATE_NODE_FUNCTION_LITERAL, TEMPLATE_NODE_RELEASE, TEMPLATE_NODE_YIELD
				Return False
			Case TEMPLATE_NODE_CALL
				' C may evaluate arguments in any order. Calls with allocating
				' arguments use ordered, rooted temporaries in the embedded emitter.
				If node.children.length < 1 Then Return False
				If node.children[0].kind <> TEMPLATE_NODE_BLOCK Or node.children[0].valueText <> "ordinary-routine-signature" Then Return False
				If EmbeddedStructCallRequiresSequence(node) Then
					Local signature:TGenericTemplateNode = node.children[0]
					If signature.identity.length Or signature.children.length <> node.children.length - 1 Then Return False
					For Local parameter:TGenericTemplateNode = EachIn signature.children
						If Int(parameter.valueText) <> PARAMETER_PASS_VALUE Then Return False
					Next
				End If
			Case TEMPLATE_NODE_OPERATOR
				If TGenericCTypes.StringTemplateType(node.semanticType) Then
					For Local operand:TGenericTemplateNode = EachIn node.children
						If Not TGenericCTypes.StringTemplateType(operand.semanticType) Then Return False
					Next
				End If
		End Select
		For Local child:TGenericTemplateNode = EachIn node.children
			If Not EmbeddedStructNode(child) Then Return False
		Next
		Return True
	End Function

	Function EmbeddedStructBaselineSupported:Int(ir:TCompilerGenericSpecializationIr)
		If Not ir Or Not ir.isStruct Or ir.staticFields.length Then Return False
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			If Not genericField Or genericField.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Or Not EmbeddedStructValueType(genericField.semanticType) Then Return False
			If genericField.initializer And Not EmbeddedStructNode(genericField.initializer) Then Return False
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
				If Not parameter Or parameter.passingMode <> PARAMETER_PASS_VALUE Or Not EmbeddedStructValueType(parameter.semanticType) Then Return False
			Next
			If Not EmbeddedStructNode(constructor.body) Then Return False
		Next
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If Not EmbeddedStructValueType(genericMethod.returnType) Then Return False
			For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
				If Not parameter Or parameter.passingMode <> PARAMETER_PASS_VALUE Or Not EmbeddedStructValueType(parameter.semanticType) Then Return False
			Next
			If Not EmbeddedStructNode(genericMethod.body) Then Return False
		Next
		Return True
	End Function

	Function EmbeddedTypeNode:Int(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr = Null)
		If Not node Then Return True
		Local structOperand:Int = TGenericCTypes.StructNullOperand(node)
		If structOperand >= 0 Then Return EmbeddedTypeNode(node.children[structOperand], ir)
		If node.kind <> TEMPLATE_NODE_SELF And node.semanticType And Not EmbeddedTypeValueType(node.semanticType, ir) Then Return False
		For Local child:TGenericTemplateNode = EachIn node.children
			If Not EmbeddedTypeNode(child, ir) Then Return False
		Next
		Return True
	End Function

	Function EmbeddedTypeValueType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If EmbeddedScalarType(value) Then Return True
		If Not value Then Return False
		If value.kind = TEMPLATE_TYPE_ARRAY Or value.kind = TEMPLATE_TYPE_CLOSURE Then Return True
		If value.kind = TEMPLATE_TYPE_BUILTIN Then Return value.symbolName.ToLower() = "string" Or value.symbolName.ToLower() = "object"
		If value.kind <> TEMPLATE_TYPE_NAMED Then Return False
		If value.runtimeKind = TEMPLATE_RUNTIME_CLASS Or value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Then Return True
		If value.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
			If value.runtimeAbiName.length Then Return True
			Local referenced:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
			Return referenced And referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT
		End If
		If value.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return TCompilerGenericSpecializationLowerer.EnumValueTypeSupported(value.runtimeValueType)
		Return False
	End Function

	Function EmbeddedTypeBaselineSupported:Int(ir:TCompilerGenericSpecializationIr)
		Return Not EmbeddedTypeBaselineUnsupportedReason(ir).length
	End Function

	Function EmbeddedTypeBaselineUnsupportedReason:String(ir:TCompilerGenericSpecializationIr)
		If ir And ir.ordinaryBase Then Return "ordinary base Type layout"
		If Not ir Then Return "missing specialization IR"
		If ir.isRoutine Or ir.isInterface Or ir.isStruct Then Return "specialization kind is not a Type"
		If ir.staticFields.length Then Return "static fields are not supported"
		For Local runtimeInterface:TTemplateTypeReference = EachIn ir.implementedRuntimeInterfaces
			Local reference:TGenericTemplateInheritanceReference = TCompilerGenericSpecializationLowerer.RuntimeInterfaceReferenceForAbi(ir.specialization, runtimeInterface.runtimeAbiName)
			If Not reference Or (Not reference.runtimeInterfaceLayoutPublished And runtimeInterface.runtimeAbiName.ToLower() <> "brl_blitz_icloseable") Then Return "ordinary Interface '" + runtimeInterface.runtimeAbiName + "' has no published slot layout"
			For Local slot:TGenericTemplateMember = EachIn reference.runtimeInterfaceSlots
				If Not slot Or Not slot.semanticType Or Not EmbeddedTypeValueType(slot.semanticType, ir) Then Return "ordinary Interface '" + runtimeInterface.runtimeAbiName + "' has an unsupported method return type"
				For Local parameter:TGenericTemplateValueParameter = EachIn slot.parameters
					If Not parameter Or (parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR) Or Not EmbeddedTypeValueType(parameter.semanticType, ir) Then Return "ordinary Interface '" + runtimeInterface.runtimeAbiName + "' has an unsupported method parameter"
				Next
			Next
		Next
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			If Not genericField Then Return "missing field IR"
			If Not EmbeddedTypeValueType(genericField.semanticType, ir) Then Return "field '" + genericField.name + "' has unsupported type '" + genericField.semanticType.CanonicalName() + "'"
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
				If Not parameter Then Return "constructor has missing parameter IR"
				If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then Return "constructor parameter '" + parameter.name + "' has unsupported passing mode"
				If Not EmbeddedTypeValueType(parameter.semanticType, ir) Then Return "constructor parameter '" + parameter.name + "' has unsupported type '" + parameter.semanticType.CanonicalName() + "'"
			Next
		Next
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If Not EmbeddedTypeValueType(genericMethod.returnType, ir) Then Return "method '" + genericMethod.name + "' has unsupported return type '" + genericMethod.returnType.CanonicalName() + "'"
			For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
				If Not parameter Then Return "method '" + genericMethod.name + "' has missing parameter IR"
				If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then Return "method '" + genericMethod.name + "' parameter '" + parameter.name + "' has unsupported passing mode"
				If Not EmbeddedTypeValueType(parameter.semanticType, ir) Then Return "method '" + genericMethod.name + "' parameter '" + parameter.name + "' has unsupported type '" + parameter.semanticType.CanonicalName() + "'"
			Next
		Next
		Return ""
	End Function

	Function EmbeddedBaselineUnsupportedReason:String(ir:TCompilerGenericSpecializationIr)
		If ir And ir.isStruct Then
			If EmbeddedStructBaselineSupported(ir) Then Return ""
			Return "Struct ABI shape or body operation is unsupported"
		End If
		If ir And ir.isInterface Then
			For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
				If Not EmbeddedTypeValueType(genericMethod.returnType, ir) Then Return "Interface method '" + genericMethod.name + "' has unsupported return type '" + genericMethod.returnType.CanonicalName() + "'"
				For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
					If Not parameter Then Return "Interface method '" + genericMethod.name + "' has missing parameter IR"
					If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then Return "Interface method '" + genericMethod.name + "' parameter '" + parameter.name + "' has unsupported passing mode"
					If Not EmbeddedTypeValueType(parameter.semanticType, ir) Then Return "Interface method '" + genericMethod.name + "' parameter '" + parameter.name + "' has unsupported type '" + parameter.semanticType.CanonicalName() + "'"
				Next
				If genericMethod.body And Not EmbeddedTypeNode(genericMethod.body, ir) Then Return "Interface method '" + genericMethod.name + "' has an unsupported body operation"
			Next
			Return ""
		End If
		If ir And Not ir.isRoutine And Not ir.isInterface Then Return EmbeddedTypeBaselineUnsupportedReason(ir)
		If Not ir Or Not ir.isRoutine Or Not ir.routine Then Return "missing routine specialization IR"
		If ir.routine.receiverType Then Return "generic method receiver ABI is unsupported"
		If Not EmbeddedRoutineValueType(ir.routine.returnType, ir) Then Return "routine has unsupported return type '" + ir.routine.returnType.CanonicalName() + "'"
		For Local parameter:TGenericTemplateValueParameter = EachIn ir.routine.parameters
			If Not parameter Then Return "routine has missing parameter IR"
			If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then Return "routine parameter '" + parameter.name + "' has unsupported passing mode"
			If Not EmbeddedRoutineValueType(parameter.semanticType, ir) Then Return "routine parameter '" + parameter.name + "' has unsupported type '" + parameter.semanticType.CanonicalName() + "'"
			If parameter.passingMode = PARAMETER_PASS_VAR And parameter.semanticType.kind = TEMPLATE_TYPE_POINTER Then Return "routine parameter '" + parameter.name + "' has unsupported pointer Var ABI"
		Next
		If Not EmbeddedRoutineNode(ir.routine.body, ir) Then Return "routine body uses an unsupported ABI shape or operation"
		Return ""
	End Function

	Function EmbeddedBaselineSupported:Int(ir:TCompilerGenericSpecializationIr)
		Return Not EmbeddedBaselineUnsupportedReason(ir).length
	End Function

	Function UnitPreamble:String(ir:TCompilerGenericSpecializationIr, includeStddef:Int = False)
		If TGenericCTypes.EmbeddedTarget(ir) Then
			Local result:String
			If includeStddef Then result :+ "#include <stddef.h>~n"
			Return result + "#include <stdint.h>~n#include <blitzmax/embedded_runtime.h>~nextern void brl_blitz_RuntimeError(const BMXEmbeddedString *message);~n" + DefiningModuleHeaderInclude(ir) + RuntimeArgumentHeaderIncludes(ir) + "~n"
		End If
		Local result:String = "#include <stddef.h>~n#include <brl.mod/blitz.mod/blitz.h>~n#include <math.h>~n" + DefiningModuleHeaderInclude(ir) + RuntimeArgumentHeaderIncludes(ir) + "~n" + TGenericCClosures.ClosureRuntimeDeclaration()
		If ir And ir.specialization And ir.specialization.debugInstrumentation And UnitUsesRawPointerElement(ir) Then
			result :+ "static inline void *bmx_generic_debug_pointer_element(void *data, ptrdiff_t index, size_t element_size) {~n"
			result :+ "    if (!data) brl_blitz_RuntimeError(bbStringFromCString(~qAttempt to access null pointer~q));~n"
			result :+ "    return (char *)data + index * (ptrdiff_t)element_size;~n}~n~n"
		End If
		Return result
	End Function

	Function UnitUsesRawPointerElement:Int(ir:TCompilerGenericSpecializationIr)
		If Not ir Then Return False
		If ir.routine And NodeUsesRawPointerElement(ir.routine.body) Then Return True
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If NodeUsesRawPointerElement(genericMethod.body) Then Return True
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			If NodeUsesRawPointerElement(constructor.body) Then Return True
		Next
		For Local instanceField:TCompilerGenericFieldIr = EachIn ir.fields
			If NodeUsesRawPointerElement(instanceField.initializer) Then Return True
		Next
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If NodeUsesRawPointerElement(staticField.initializer) Then Return True
		Next
		Return False
	End Function

	Function NodeUsesRawPointerElement:Int(node:TGenericTemplateNode)
		If Not node Then Return False
		If node.kind = TEMPLATE_NODE_ARRAY_ELEMENT And node.children.length And node.children[0].semanticType And node.children[0].semanticType.kind = TEMPLATE_TYPE_POINTER Then Return True
		For Local child:TGenericTemplateNode = EachIn node.children
			If NodeUsesRawPointerElement(child) Then Return True
		Next
		Return False
	End Function

	Function DeclarationGuard:String(kind:String, abiName:String)
		Return "BMX_GENERIC_" + TCompilerAbiNamer.Sanitize(kind + "_" + abiName).ToUpper()
	End Function

	Function DefiningModuleHeaderInclude:String(ir:TCompilerGenericSpecializationIr)
		If Not ir Or Not ir.specialization Or Not ir.specialization.artifact Or Not ir.specialization.artifact.identity Then Return ""
		If ir.specialization.definingSourceUnitPath.length Then Return SourceUnitHeaderInclude(ir.specialization.definingSourceUnitPath, ir.specialization.configuration)
		If ir.specialization.applicationSourceOwned Then Return ""
		Return ModuleHeaderInclude(ir.specialization.artifact.identity.moduleName, ir.specialization.configuration)
	End Function

	Function SourceUnitHeaderInclude:String(sourceUnitPath:String, configuration:TCompilerGenericConfiguration)
		Local normalized:String = sourceUnitPath.Replace("\", "/")
		If Not normalized.length Or Not configuration Or Not configuration.buildMode.length Or Not configuration.targetPlatform.length Or Not configuration.targetArchitecture.length Then Return ""
		Local sourceDirectory:String = ExtractDir(normalized)
		If sourceDirectory.length Then sourceDirectory :+ "/"
		Local mung:String = configuration.buildMode.ToLower() + "." + configuration.targetPlatform.ToLower() + "." + configuration.targetArchitecture.ToLower()
		If configuration.applicationCacheTag.length Then mung = configuration.applicationCacheTag + "." + mung
		Return "#include <" + sourceDirectory + ".bmx/" + StripDir(normalized) + "." + mung + ".h>~n"
	End Function

	Function ModuleHeaderInclude:String(moduleIdentity:String, configuration:TCompilerGenericConfiguration)
		Local moduleName:String = moduleIdentity.ToLower()
		If Not moduleName.length Or moduleName.StartsWith("source:") Then Return ""
		Local dot:Int = moduleName.FindLast(".")
		If dot < 0 Or dot = moduleName.length - 1 Then Return ""
		If Not configuration Or Not configuration.buildMode.length Or Not configuration.targetPlatform.length Or Not configuration.targetArchitecture.length Then Return ""
		Local moduleLeaf:String = moduleName[dot + 1..]
		Local modulePath:String = moduleName.Replace(".", ".mod/") + ".mod"
		Local mung:String = configuration.buildMode.ToLower() + "." + configuration.targetPlatform.ToLower() + "." + configuration.targetArchitecture.ToLower()
		' C99 inline definitions in the runtime headers have matching external
		' definitions in the runtime library. Include the authoritative module
		' header normally; compiler-owned standard macros must not be rewritten.
		Return "#include <" + modulePath + "/.bmx/" + moduleLeaf + ".bmx." + mung + ".h>~n"
	End Function

	Function RuntimeArgumentHeaderIncludes:String(ir:TCompilerGenericSpecializationIr)
		If Not ir Or Not ir.specialization Then Return ""
		Local emitted:TMap = New TMap
		Local result:String
		For Local argument:TTemplateTypeReference = EachIn ir.specialization.key.typeArguments
			result :+ RuntimeTypeHeaderIncludesForSpecialization(argument, ir.specialization, emitted)
		Next
		For Local argument:TTemplateTypeReference = EachIn ir.specialization.key.containingTypeArguments
			result :+ RuntimeTypeHeaderIncludesForSpecialization(argument, ir.specialization, emitted)
		Next
		If ir.routine Then result :+ RuntimeMethodHeaderIncludes(ir.routine, ir.specialization, emitted)
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			result :+ RuntimeMethodHeaderIncludes(irMethod, ir.specialization, emitted)
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result :+ RuntimeMethodHeaderIncludes(constructor, ir.specialization, emitted)
		Next
		Return result
	End Function

	Function RuntimeMethodHeaderIncludes:String(irMethod:TCompilerGenericMethodIr, specialization:TGenericSpecializationNode, emitted:TMap)
		If Not irMethod Then Return ""
		Local result:String = RuntimeTypeHeaderIncludesForSpecialization(irMethod.returnType, specialization, emitted)
		result :+ RuntimeTypeHeaderIncludesForSpecialization(irMethod.receiverType, specialization, emitted)
		For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
			If parameter Then result :+ RuntimeTypeHeaderIncludesForSpecialization(parameter.semanticType, specialization, emitted)
		Next
		Return result
	End Function

	' Compatibility entry point used by focused emitter tests and callers which
	' only have a target configuration rather than an application plan.
	Function RuntimeTypeHeaderIncludes:String(value:TTemplateTypeReference, configuration:TCompilerGenericConfiguration, emitted:TMap)
		Local specialization:TGenericSpecializationNode = New TGenericSpecializationNode
		specialization.configuration = configuration
		Return RuntimeTypeHeaderIncludesForSpecialization(value, specialization, emitted)
	End Function

	Function RuntimeTypeHeaderIncludesForSpecialization:String(value:TTemplateTypeReference, specialization:TGenericSpecializationNode, emitted:TMap)
		If Not value Then Return ""
		Local result:String
		If value.elementType Then result :+ RuntimeTypeHeaderIncludesForSpecialization(value.elementType, specialization, emitted)
		For Local argument:TTemplateTypeReference = EachIn value.arguments
			result :+ RuntimeTypeHeaderIncludesForSpecialization(argument, specialization, emitted)
		Next
		If specialization And specialization.artifact And specialization.artifact.identity And value.kind = TEMPLATE_TYPE_NAMED Then
			Local ownIdentity:TGenericTemplateIdentity = specialization.artifact.identity
			If value.moduleName.ToLower() = ownIdentity.moduleName.ToLower() And value.symbolName.ToLower() = ownIdentity.qualifiedName.ToLower() Then Return result
			' A generic Method imported from a quoted source already includes its
			' containing Type/Struct's physical runtime header. The routine artifact's
			' qualified name includes the Method, so the declaration-identity test
			' above cannot recognize its receiver as self-owned. Match the serialized
			' containing type instead of inventing an application.mod header for it.
			If specialization.definingSourceUnitPath.length And specialization.artifact.containingType Then
				Local containingType:TTemplateTypeReference = specialization.artifact.containingType
				If value.CanonicalName() = containingType.CanonicalName() Then Return result
				If value.runtimeAbiName.length And value.runtimeAbiName = containingType.runtimeAbiName Then Return result
			End If
		End If
		' Canonical generic Struct layouts come from their specialization
		' declarations. Only ordinary Structs have a runtime header of their own.
		If value.runtimeKind <> TEMPLATE_RUNTIME_STRUCT Or Not value.runtimeAbiName.length Or Not value.moduleName.length Then Return result
		Local sourceUnitPath:String
		If specialization And specialization.runtimeStructSourceUnits And value.runtimeAbiName.length Then sourceUnitPath = String(specialization.runtimeStructSourceUnits.ValueForKey(value.runtimeAbiName.ToLower()))
		Local key:String = value.moduleName.ToLower()
		If sourceUnitPath.length Then key = "source:" + sourceUnitPath.ToLower()
		If emitted.Contains(key) Then Return result
		emitted.Insert(key, value)
		If sourceUnitPath.length Then Return result + SourceUnitHeaderInclude(sourceUnitPath, specialization.configuration)
		' Source-local layouts are already coupled through the owning runtime
		' header selected by the build-output planner.
		If key.StartsWith("source:") Then Return result
		' Quoted application sources use their physical .bmx path as semantic
		' ownership.  Treating that spelling as a dotted module identity creates
		' synthetic paths such as left.mod/bmx.mod; its sibling runtime header is
		' the actual layout authority for an ordinary Struct type argument.
		If value.moduleName.ToLower().EndsWith(".bmx") Then Return result + SourceUnitHeaderInclude(value.moduleName, specialization.configuration)
		Return result + ModuleHeaderInclude(value.moduleName, specialization.configuration)
	End Function

	Function AppendClassTableDeclaration(result:TStringBuilder, classIr:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not result Or Not classIr Or Not classIr.specialization Then Return
		Local abiName:String = classIr.specialization.readableAbiName
		result.Append("struct " + abiName + "_class {~n")
		result.Append("    BBClass *super;~n    void (*free)(BBObject *o);~n    BBDebugScope *debug_scope;~n")
		result.Append("    unsigned int instance_size;~n    void (*ctor)(BBOBJECT o);~n    void (*dtor)(BBOBJECT o);~n")
		result.Append("    BBSTRING (*ToString)(BBOBJECT x);~n    int (*Compare)(BBOBJECT x, BBOBJECT y);~n")
		result.Append("    BBOBJECT (*SendMessage)(BBOBJECT o, BBOBJECT m, BBOBJECT s);~n")
		result.Append("    BBUINT (*HashCode)(BBOBJECT o);~n    BBINT (*Equals)(BBOBJECT o, BBOBJECT y);~n")
		result.Append("    BBINTERFACETABLE itable;~n    void *extra;~n    unsigned int obj_size;~n")
		result.Append("    unsigned int instance_count;~n    unsigned int fields_offset;~n")
		For Local irMethod:TCompilerGenericMethodIr = EachIn classIr.methods
			If irMethod.isDestructor Then Continue
			Local methodOwnerName:String = abiName
			If irMethod.declaringSpecialization Then methodOwnerName = irMethod.declaringSpecialization.readableAbiName
			If irMethod.ordinaryOwner.length Then methodOwnerName = irMethod.ordinaryOwner
			result.Append("    " + MethodPointerDeclaration(irMethod, methodOwnerName, classIr, diagnostics) + ";~n")
		Next
		result.Append("};~n")
	End Function

	Function EmitDeclarations:String(ir:TCompilerGenericSpecializationIr, diagnostics:String[] Var, includeReferencedInterfaces:Int = True, includeReferencedStructs:Int = True, emittedClassLayouts:TMap = Null)
		Local structured:TCompilerDiagnostic[]
		Local result:String = EmitDeclarations(ir, structured, includeReferencedInterfaces, includeReferencedStructs, emittedClassLayouts)
		For Local diagnostic:TCompilerDiagnostic = EachIn structured
			diagnostics :+ [diagnostic.code + " " + diagnostic.message]
		Next
		Return result
	End Function

	Function EmitDeclarations:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, includeReferencedInterfaces:Int = True, includeReferencedStructs:Int = True, emittedClassLayouts:TMap = Null)
		If Not ir Or Not ir.specialization Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3020", TBccMessages.GenericTypedGenericSpecializationIrRequiredDeclarationEmission())]
			Return ""
		End If
		Local abiName:String = ir.specialization.readableAbiName
		If ir.isRoutine Then Return EmitRoutineDeclarations(ir, diagnostics)
		If ir.isInterface Then Return EmitInterfaceDeclarations(ir, diagnostics)
		If ir.isStruct Then Return EmitStructDeclarations(ir, diagnostics, includeReferencedStructs)
		If TGenericCTypes.EmbeddedTarget(ir) Then Return EmitEmbeddedTypeDeclarations(ir, diagnostics)
		If Not emittedClassLayouts Then emittedClassLayouts = New TMap
		Local result:TStringBuilder = New TStringBuilder(4096)
		result.Append("struct " + abiName + "_obj;~n")
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If TGenericCTypes.IsRoutineSpecialization(referenced) Then Continue
			If referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_CLASS Then result.Append("struct " + referenced.readableAbiName + "_obj;~n")
		Next
		Local referencedStructEmitted:TMap = New TMap
		Local referencedStructVisiting:TMap = New TMap
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If TGenericCTypes.IsRoutineSpecialization(referenced) Then Continue
			If referenced.IsAbiReferenceOnly() Then Continue
			If referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then
				If includeReferencedInterfaces Then result.Append(EmitReferencedInterfaceDeclarations(referenced, ir, diagnostics))
				Continue
			End If
			If referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then
				If includeReferencedStructs Then
					Local referencedStructIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referenced, diagnostics)
					If referencedStructIr Then result.Append(EmitStructDeclarationTree(referencedStructIr, referencedStructEmitted, referencedStructVisiting, diagnostics))
				End If
				Continue
			End If
			result.Append("struct " + referenced.readableAbiName + "_obj;~n")
			result.Append("struct " + referenced.readableAbiName + "_class;~n")
			result.Append("extern struct " + referenced.readableAbiName + "_class " + referenced.readableAbiName + ";~n")
			result.Append("void " + referenced.readableAbiName + "_register(void);~n")
			result.Append("struct " + referenced.readableAbiName + "_obj *" + referenced.readableAbiName + "_New(BBClass *clas);~n")
			Local referencedClassIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referenced, diagnostics)
			If referencedClassIr Then
				result.Append(EmitStaticFieldDeclarations(referencedClassIr, diagnostics))
				For Local constructor:TCompilerGenericMethodIr = EachIn referencedClassIr.constructors
					result.Append("struct " + referenced.readableAbiName + "_obj *" + constructor.abiName + "(BBClass *clas" + TypeConstructorParameters(constructor, referencedClassIr, True) + ");~n")
					result.Append("void " + constructor.abiName + "_init(struct " + referenced.readableAbiName + "_obj *self" + TypeConstructorParameters(constructor, referencedClassIr, True) + ");~n")
				Next
			End If
		Next
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If TGenericCTypes.IsRoutineSpecialization(referenced) Then Continue
			If referenced.IsAbiReferenceOnly() Then Continue
			If referenced = ir.specialization Or referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_CLASS Or emittedClassLayouts.Contains(referenced.key.CanonicalName()) Then Continue
			Local referencedClassIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referenced, diagnostics)
			If Not referencedClassIr Then Continue
			Local referencedGuard:String = TGenericCDeclarations.DeclarationGuard("class", referenced.readableAbiName)
			result.Append("#ifndef " + referencedGuard + "~n#define " + referencedGuard + "~n")
			AppendClassTableDeclaration(result, referencedClassIr, diagnostics)
			result.Append("struct " + referenced.readableAbiName + "_obj {~n    struct " + referenced.readableAbiName + "_class *clas;~n")
			For Local referencedField:TCompilerGenericFieldIr = EachIn referencedClassIr.fields
				Local referencedFieldType:String = TGenericCTypes.CType(referencedField.semanticType, referencedClassIr)
				If Not referencedFieldType.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3022", TBccMessages.GenericReferencedFieldCAbiType(referencedField.name))]
					Continue
				End If
				result.Append("    " + referencedFieldType + " " + referencedField.abiName + ";~n")
			Next
			result.Append("};~n#endif~n")
			emittedClassLayouts.Insert(referenced.key.CanonicalName(), referenced)
		Next
		For Local referencedRoutine:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If Not TGenericCTypes.IsRoutineSpecialization(referencedRoutine) Then Continue
			Local referencedRoutineIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referencedRoutine, diagnostics)
			If referencedRoutineIr Then result.Append(EmitRoutineDeclarations(referencedRoutineIr, diagnostics))
		Next
		Local referencedCallDeclarations:TMap = New TMap
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			result.Append(EmitReferencedCallDeclarations(staticField.initializer, ir, referencedCallDeclarations, diagnostics))
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result.Append(EmitReferencedCallDeclarations(constructor.body, ir, referencedCallDeclarations, diagnostics))
		Next
		For Local ownerMethod:TCompilerGenericMethodIr = EachIn ir.methods
			result.Append(EmitReferencedCallDeclarations(ownerMethod.body, ir, referencedCallDeclarations, diagnostics))
		Next
		Local declarationGuard:String = TGenericCDeclarations.DeclarationGuard("class", abiName)
		result.Append("#ifndef " + declarationGuard + "~n#define " + declarationGuard + "~n")
		result.Append("struct " + abiName + "_obj;~n")
		AppendClassTableDeclaration(result, ir, diagnostics)
		If Not emittedClassLayouts.Contains(ir.specialization.key.CanonicalName()) Then
			result.Append("struct " + abiName + "_obj {~n    struct " + abiName + "_class *clas;~n")
			For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
				Local cFieldType:String = TGenericCTypes.CType(irField.semanticType, ir)
				If Not cFieldType.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3022", TBccMessages.GenericFieldCAbiType(irField.name))]
					Continue
				End If
				result.Append("    " + TGenericCTypes.CStorageDeclaration(irField.semanticType, irField.abiName, ir) + ";~n")
			Next
			result.Append("};~n")
			emittedClassLayouts.Insert(ir.specialization.key.CanonicalName(), ir.specialization)
		End If
		result.Append("#endif~n")
		result.Append(EmitStaticFieldDeclarations(ir, diagnostics))
		result.Append("extern struct " + abiName + "_class " + abiName + ";~n")
		result.Append("void " + abiName + "_register(void);~n")
		If HasThreadedStaticFields(ir) Then result.Append("void " + ThreadInitializationName(ir) + "(void);~n")
		result.Append("struct " + abiName + "_obj *" + abiName + "_New(BBClass *clas);~n")
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result.Append("struct " + abiName + "_obj *" + constructor.abiName + "(BBClass *clas" + TypeConstructorParameters(constructor, ir, True) + ");~n")
		Next
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If irMethod.ordinaryOwner.length Then Continue
			Local cReturnType:String = TGenericCTypes.CType(irMethod.returnType, ir)
			If Not cReturnType.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3021", TBccMessages.GenericMethodCAbiType(irMethod.name))]
				Continue
			End If
			Local methodOwnerName:String = abiName
			If irMethod.declaringSpecialization Then methodOwnerName = irMethod.declaringSpecialization.readableAbiName
			Local methodParameters:String
			If Not irMethod.isTypeFunction Then methodParameters = "struct " + methodOwnerName + "_obj *self"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				If methodParameters.length Then methodParameters :+ ", "
				methodParameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			If Not methodParameters.length Then methodParameters = "void"
			result.Append(TGenericCTypes.CFunctionDeclaration(irMethod.returnType, irMethod.abiName, methodParameters, ir) + ";~n")
		Next
		Return result.ToString()
	End Function

	Function EmitEmbeddedTypeDeclarations:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local result:String
		Local emittedStructs:TMap = New TMap
		Local visitingStructs:TMap = New TMap
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If TGenericCTypes.IsRoutineSpecialization(referenced) Or referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT Then Continue
			Local referencedIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referenced, diagnostics)
			If referencedIr Then result :+ EmitStructDeclarationTree(referencedIr, emittedStructs, visitingStructs, diagnostics)
		Next
		Return result + EmitEmbeddedTypeDeclarationTree(ir, diagnostics, New TMap, New TMap)
	End Function

	Function EmitEmbeddedTypeDeclarationTree:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, emitted:TMap, visiting:TMap)
		If Not ir Or Not ir.specialization Then Return ""
		Local key:String = ir.specialization.key.CanonicalName()
		If emitted.Contains(key) Then Return ""
		If visiting.Contains(key) Then Return "struct " + ir.specialization.readableAbiName + "_obj;~n"
		visiting.Insert(key, ir.specialization)
		Local result:String
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If TGenericCTypes.IsRoutineSpecialization(referenced) Or referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_CLASS Then Continue
			Local referencedIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referenced, diagnostics)
			If referencedIr Then result :+ EmitEmbeddedTypeDeclarationTree(referencedIr, diagnostics, emitted, visiting)
		Next
		visiting.Remove(key)
		emitted.Insert(key, ir.specialization)
		Return result + EmitEmbeddedTypeDeclarationOwn(ir, diagnostics)
	End Function

	Function EmitEmbeddedTypeDeclarationOwn:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local abiName:String = ir.specialization.readableAbiName
		Local guard:String = DeclarationGuard("pico_class", abiName)
		Local result:String
		For Local referencedInterface:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If referencedInterface.IsAbiReferenceOnly() Or referencedInterface.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_INTERFACE Then Continue
			result :+ EmitEmbeddedReferencedInterfaceDeclarations(referencedInterface, ir, diagnostics)
		Next
		For Local interfaceNode:TGenericSpecializationNode = EachIn ir.implementedInterfaces
			result :+ EmitEmbeddedReferencedInterfaceDeclarations(interfaceNode, ir, diagnostics)
		Next
		result :+ "#ifndef " + guard + "~n#define " + guard + "~n"
		result :+ "struct " + abiName + "_obj {~n    BMXEmbeddedObject object;~n"
		For Local genericField:TCompilerGenericFieldIr = EachIn ir.fields
			Local declaration:String = TGenericCTypes.CStorageDeclaration(genericField.semanticType, genericField.abiName, ir)
			If Not declaration.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3022", TBccMessages.GenericFieldEmbeddedCAbiType(genericField.name))]
				Continue
			End If
			result :+ "    " + declaration + ";~n"
		Next
		result :+ "};~n"
		result :+ "extern const BMXEmbeddedTypeDescriptor " + abiName + "_type;~n"
		result :+ "void " + abiName + "_register(void);~n"
		result :+ "struct " + abiName + "_obj *" + abiName + "_New(void);~n"
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			result :+ "struct " + abiName + "_obj *" + constructor.abiName + "(" + EmbeddedTypeConstructorParameters(constructor, ir, True) + ");~n"
			result :+ "void " + constructor.abiName + "_init(struct " + abiName + "_obj *self" + TypeConstructorParameters(constructor, ir, True) + ");~n"
		Next
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			Local parameters:String
			Local methodOwnerName:String = abiName
			If genericMethod.declaringSpecialization Then methodOwnerName = genericMethod.declaringSpecialization.readableAbiName
			If Not genericMethod.isTypeFunction Then parameters = "struct " + methodOwnerName + "_obj *self"
			For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
				If parameters.length Then parameters :+ ", "
				parameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			If Not parameters.length Then parameters = "void"
			result :+ TGenericCTypes.CFunctionDeclaration(genericMethod.returnType, genericMethod.abiName, parameters, ir) + ";~n"
		Next
		If EmbeddedGenericTypeHasFinalizer(ir) Then result :+ "void " + EmbeddedGenericFinalizerName(ir.specialization) + "(void *object);~n"
		Return result + "#endif~n"
	End Function

	Function EmbeddedTypeConstructorParameters:String(constructor:TCompilerGenericMethodIr, ir:TCompilerGenericSpecializationIr, includeNames:Int)
		If Not constructor Or Not constructor.parameters.length Then Return "void"
		Local result:String
		For Local index:Int = 0 Until constructor.parameters.length
			If index Then result :+ ", "
			Local name:String
			If includeNames Then name = TCompilerAbiNamer.Sanitize(constructor.parameters[index].name)
			result :+ TGenericCTypes.CValueDeclaration(constructor.parameters[index].semanticType, name, ir, constructor.parameters[index].passingMode)
		Next
		Return result
	End Function

	Function EmitRoutineDeclarations:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Or Not ir.routine Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3020", TBccMessages.GenericTypedGenericRoutineIrRequiredDeclarationEmission())]
			Return ""
		End If
		Local parameters:String
		If ir.routine.receiverType Then
			parameters :+ RoutineReceiverCType(ir.routine, ir) + " self"
			If ir.routine.parameters.length Then parameters :+ ", "
		Else If Not ir.routine.parameters.length Then
			parameters :+ "void"
		End If
		If ir.routine.parameters.length Then
			For Local index:Int = 0 Until ir.routine.parameters.length
				If index Then parameters :+ ", "
				Local parameter:TGenericTemplateValueParameter = ir.routine.parameters[index]
				parameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
		End If
		Local result:String = TGenericCTypes.CFunctionDeclaration(ir.routine.returnType, ir.routine.abiName, parameters, ir) + ";~n"
		If DynamicMethodDispatcher(ir) Then
			Local callbackParameters:String = "BBOBJECT self"
			For Local parameter:TGenericTemplateValueParameter = EachIn ir.routine.parameters
				callbackParameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			result :+ "typedef " + TGenericCTypes.CFunctionPointerDeclaration(ir.routine.returnType, DynamicDispatcherCallbackName(ir), callbackParameters, ir) + ";~n"
			result :+ "void " + DynamicDispatcherRegisterName(ir) + "(BBClass *owner, " + DynamicDispatcherCallbackName(ir) + " implementation);~n"
		End If
		Return result
	End Function

	Function EmitStructDeclarations:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, includeReferencedStructs:Int = True)
		Local emitted:TMap = New TMap
		Local visiting:TMap = New TMap
		If Not includeReferencedStructs Then
			emitted.Insert(ir.specialization.key.CanonicalName(), ir.specialization)
			Return EmitStructDeclarationOwn(ir, diagnostics)
		End If
		Return EmitStructDeclarationTree(ir, emitted, visiting, diagnostics)
	End Function

	Function EmitStructDeclarationTree:String(ir:TCompilerGenericSpecializationIr, emitted:TMap, visiting:TMap, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Or Not ir.specialization Then Return ""
		Local key:String = ir.specialization.key.CanonicalName()
		If emitted.Contains(key) Then Return ""
		If visiting.Contains(key) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3028", TBccMessages.GenericRecursiveGenericStructDeclarationLayoutReached(key))]
			Return ""
		End If
		visiting.Insert(key, ir.specialization)
		Local result:String
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT Then Continue
			Local referencedIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referenced, diagnostics)
			If referencedIr Then result :+ EmitStructDeclarationTree(referencedIr, emitted, visiting, diagnostics)
		Next
		visiting.Remove(key)
		emitted.Insert(key, ir.specialization)
		Return result + EmitStructDeclarationOwn(ir, diagnostics)
	End Function

	Function EmitStructDeclarationOwn:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local abiName:String = ir.specialization.readableAbiName
		Local declarationGuard:String = TGenericCDeclarations.DeclarationGuard("struct", abiName)
		Local result:String = "#ifndef " + declarationGuard + "~n#define " + declarationGuard + "~n"
		result :+ "struct " + abiName + " {~n"
		If Not ir.fields.length Then result :+ "    unsigned char bmx_empty;~n"
		For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
			Local cFieldType:String = TGenericCTypes.CType(irField.semanticType, ir)
			If Not cFieldType.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3022", TBccMessages.GenericStructFieldCAbiType(irField.name))]
				Continue
			End If
			result :+ "    " + TGenericCTypes.CStorageDeclaration(irField.semanticType, irField.abiName, ir) + ";~n"
		Next
		result :+ "};~n#endif~n"
		result :+ EmitStaticFieldDeclarations(ir, diagnostics)
		If ir.constructors.length Then
			For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
				result :+ "struct " + abiName + " " + constructor.abiName + "(" + StructConstructorParameters(constructor, ir, True) + ");~n"
			Next
		Else
			result :+ "struct " + abiName + " " + abiName + "_New(void);~n"
		End If
		result :+ "struct " + abiName + " " + abiName + "_New_ObjectNew(void);~n"
		result :+ TCompilerStructComparison.Prototype(abiName, False) + ";~n"
		result :+ TCompilerStructComparison.Prototype(abiName, False, True) + ";~n"
		result :+ TCompilerStructComparison.Prototype(abiName, True) + ";~n"
		result :+ TCompilerStructComparison.HashPrototype(abiName) + ";~n"
		' Referencing specialization units allocate and slice Arrays of this
		' Struct through helpers owned by the Struct specialization unit. Publish
		' that support ABI alongside the retained layout and constructors so every
		' standalone C99 unit has declarations before use.
		result :+ "void " + abiName + "_register(void);~n"
		If HasThreadedStaticFields(ir) Then result :+ "void " + ThreadInitializationName(ir) + "(void);~n"
		result :+ "void bbStructElementInit_" + abiName + "(void *bmx_value);~n"
		If TGenericCTypes.EmbeddedTarget(ir) Then result :+ "extern const BMXEmbeddedValueDescriptor " + TGenericCTypes.EmbeddedGenericStructDescriptorAbiName(abiName) + ";~n"
		If Not TGenericCTypes.EmbeddedTarget(ir) Then
			result :+ "BBArray *bbArrayNew1DStruct_" + abiName + "(int length);~n"
			result :+ "BBArray *bbArraySliceStruct_" + abiName + "(BBArray *inarr, int beg, int end);~n"
		End If
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			Local cReturnType:String = TGenericCTypes.CType(irMethod.returnType, ir)
			If Not cReturnType.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3021", TBccMessages.GenericStructMethodCAbiType(irMethod.name))]
				Continue
			End If
			Local methodParameters:String
			If Not irMethod.isStatic Then methodParameters = "struct " + abiName + " *self"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				If methodParameters.length Then methodParameters :+ ", "
				methodParameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			If Not methodParameters.length Then methodParameters = "void"
			result :+ TGenericCTypes.CFunctionDeclaration(irMethod.returnType, irMethod.abiName, methodParameters, ir) + ";~n"
		Next
		Return result
	End Function

	Function EmitStaticFieldDeclarations:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Then Return ""
		Local result:String
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			Local declaration:String = TGenericCTypes.CStorageDeclaration(staticField.semanticType, staticField.abiName, ir)
			If Not declaration.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3022", TBccMessages.GenericStaticMemberCAbiType(staticField.name))]
				Continue
			End If
			Local threadedPrefix:String
			If staticField.isThreadedGlobal Then threadedPrefix = "BBThreadLocal "
			result :+ "extern " + threadedPrefix + declaration + ";~n"
		Next
		Return result
	End Function

	Function StructConstructorParameters:String(constructor:TCompilerGenericMethodIr, ir:TCompilerGenericSpecializationIr, includeNames:Int)
		If Not constructor Or Not constructor.parameters.length Then Return "void"
		Local result:String
		For Local index:Int = 0 Until constructor.parameters.length
			If index Then result :+ ", "
			Local parameter:TGenericTemplateValueParameter = constructor.parameters[index]
			Local parameterName:String
			If includeNames Then parameterName = StructConstructorParameterName(parameter.name)
			result :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, parameterName, ir, parameter.passingMode)
		Next
		Return result
	End Function

	Function EmitReferencedInterfaceDeclarations:String(node:TGenericSpecializationNode, ownerIr:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If TGenericCTypes.EmbeddedTarget(ownerIr) Then Return EmitEmbeddedReferencedInterfaceDeclarations(node, ownerIr, diagnostics)
		Local result:String
		Local interfaceIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(node, diagnostics)
		If interfaceIr Then
			result :+ InterfaceClassForwardDeclarations(interfaceIr)
			Local emittedStructs:TMap = New TMap
			Local visitingStructs:TMap = New TMap
			For Local referenced:TGenericSpecializationNode = EachIn interfaceIr.referencedSpecializations
				If referenced.IsAbiReferenceOnly() Or referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT Then Continue
				Local referencedIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referenced, diagnostics)
				If referencedIr Then result :+ EmitStructDeclarationTree(referencedIr, emittedStructs, visitingStructs, diagnostics)
			Next
		End If
		Local declarationGuard:String = TGenericCDeclarations.DeclarationGuard("interface", node.readableAbiName + "_methods")
		result :+ "#ifndef " + declarationGuard + "~n#define " + declarationGuard + "~n"
		result :+ "struct " + node.readableAbiName + "_methods {~n"
		Local methods:TCompilerGenericMethodIr[] = TCompilerGenericSpecializationLowerer.EffectiveInterfaceMethods(node, ownerIr, diagnostics)
		For Local interfaceMethod:TCompilerGenericMethodIr = EachIn methods
			Local cReturnType:String = TGenericCTypes.CType(interfaceMethod.returnType, ownerIr)
			If Not cReturnType.length Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC3021", TBccMessages.GenericInterfaceMethodCAbiType(interfaceMethod.name))]; Continue
			Local parameters:String = "BBOBJECT"
			For Local parameter:TGenericTemplateValueParameter = EachIn interfaceMethod.parameters
				parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ownerIr, parameter.passingMode)
			Next
			result :+ "    " + TGenericCTypes.CFunctionPointerDeclaration(interfaceMethod.returnType, interfaceMethod.slotName, parameters, ownerIr) + ";~n"
		Next
		If Not methods.length Then result :+ "    void *reserved;~n"
		result :+ "};~n#endif~nextern const struct BBInterface " + node.readableAbiName + "_ifc;~n"
		result :+ "void " + node.readableAbiName + "_register(void);~n"
		For Local interfaceMethod:TCompilerGenericMethodIr = EachIn methods
			If interfaceMethod.interfaceMethodKind <> TEMPLATE_INTERFACE_METHOD_DEFAULT Then Continue
			Local cReturnType:String = TGenericCTypes.CType(interfaceMethod.returnType, ownerIr)
			If Not cReturnType.length Then Continue
			Local parameters:String = "BBOBJECT"
			For Local parameter:TGenericTemplateValueParameter = EachIn interfaceMethod.parameters
				parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ownerIr, parameter.passingMode)
			Next
			result :+ TGenericCTypes.CFunctionDeclaration(interfaceMethod.returnType, interfaceMethod.abiName, parameters, ownerIr, "extern ") + ";~n"
		Next
		For Local interfaceMethod:TCompilerGenericMethodIr = EachIn methods
			Local cReturnType:String = TGenericCTypes.CType(interfaceMethod.returnType, ownerIr)
			If Not cReturnType.length Then Continue
			Local helperName:String = InterfaceCallHelperName(node, interfaceMethod)
			Local parameters:String = "BBOBJECT receiver"
			For Local parameterIndex:Int = 0 Until interfaceMethod.parameters.length
				Local parameter:TGenericTemplateValueParameter = interfaceMethod.parameters[parameterIndex]
				parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "bmx_arg" + parameterIndex, ownerIr, parameter.passingMode)
			Next
			result :+ TGenericCTypes.CFunctionDeclaration(interfaceMethod.returnType, helperName, parameters, ownerIr, "static inline ") + " {~n    "
			If cReturnType <> "void" Then result :+ "return "
			result :+ "((struct " + node.readableAbiName + "_methods *)bbObjectInterface(receiver, (BBInterface *)&" + node.readableAbiName + "_ifc))->" + interfaceMethod.slotName + "(receiver"
			For Local parameterIndex:Int = 0 Until interfaceMethod.parameters.length
				result :+ ", bmx_arg" + parameterIndex
			Next
			result :+ ");~n}~n"
		Next
		Return result
	End Function

	Function InterfaceCallHelperName:String(interfaceNode:TGenericSpecializationNode, interfaceMethod:TCompilerGenericMethodIr)
		Return TCompilerAbiNamer.Sanitize(interfaceNode.readableAbiName + "_call_" + interfaceMethod.slotName)
	End Function

	Function EmitInterfaceDeclarations:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If TGenericCTypes.EmbeddedTarget(ir) Then Return EmitEmbeddedInterfaceDeclarations(ir, diagnostics)
		Local abiName:String = ir.specialization.readableAbiName
		Local declarationGuard:String = TGenericCDeclarations.DeclarationGuard("interface", abiName + "_methods")
		Local result:String = InterfaceClassForwardDeclarations(ir)
		' Interface method tables and inline call helpers use Struct results and
		' parameters by value. C99 requires those generic Struct layouts to be
		' complete before the function-pointer declarations, not merely forward
		' declared later in another specialization unit.
		Local emittedStructs:TMap = New TMap
		Local visitingStructs:TMap = New TMap
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If referenced.IsAbiReferenceOnly() Or referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT Then Continue
			Local referencedIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referenced, diagnostics)
			If referencedIr Then result :+ EmitStructDeclarationTree(referencedIr, emittedStructs, visitingStructs, diagnostics)
		Next
		result :+ "#ifndef " + declarationGuard + "~n#define " + declarationGuard + "~n"
		result :+ "struct " + abiName + "_methods {~n"
		If Not ir.methods.length Then result :+ "    void *reserved;~n"
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			Local returnType:String = TGenericCTypes.CType(irMethod.returnType, ir)
			If Not returnType.length Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC3021", TBccMessages.GenericInterfaceMethodCAbiType(irMethod.name))]; Continue
			Local parameters:String = "BBOBJECT"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
			Next
			result :+ "    " + TGenericCTypes.CFunctionPointerDeclaration(irMethod.returnType, irMethod.slotName, parameters, ir) + ";~n"
		Next
		result :+ "};~n#endif~n"
		result :+ "extern const struct BBInterface " + abiName + "_ifc;~n"
		result :+ "void " + abiName + "_register(void);~n"
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If irMethod.interfaceMethodKind <> TEMPLATE_INTERFACE_METHOD_DEFAULT Then Continue
			Local returnType:String = TGenericCTypes.CType(irMethod.returnType, ir)
			If Not returnType.length Then Continue
			Local parameters:String = "BBOBJECT"
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
			Next
			result :+ TGenericCTypes.CFunctionDeclaration(irMethod.returnType, irMethod.abiName, parameters, ir, "extern ") + ";~n"
		Next
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			Local returnType:String = TGenericCTypes.CType(irMethod.returnType, ir)
			If Not returnType.length Then Continue
			Local helperName:String = InterfaceCallHelperName(ir.specialization, irMethod)
			Local parameters:String = "BBOBJECT receiver"
			For Local parameterIndex:Int = 0 Until irMethod.parameters.length
				Local parameter:TGenericTemplateValueParameter = irMethod.parameters[parameterIndex]
				parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "bmx_arg" + parameterIndex, ir, parameter.passingMode)
			Next
			result :+ TGenericCTypes.CFunctionDeclaration(irMethod.returnType, helperName, parameters, ir, "static inline ") + " {~n    "
			If returnType <> "void" Then result :+ "return "
			result :+ "((struct " + abiName + "_methods *)bbObjectInterface(receiver, (BBInterface *)&" + abiName + "_ifc))->" + irMethod.slotName + "(receiver"
			For Local parameterIndex:Int = 0 Until irMethod.parameters.length
				result :+ ", bmx_arg" + parameterIndex
			Next
			result :+ ");~n}~n"
		Next
		Return result
	End Function

	Function EmitEmbeddedReferencedInterfaceDeclarations:String(node:TGenericSpecializationNode, ownerIr:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local interfaceIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(node, diagnostics)
		If Not interfaceIr Then Return ""
		Return EmitEmbeddedInterfaceDeclarations(interfaceIr, diagnostics)
	End Function

	Function OrdinaryClassForwardDeclarations:String(value:TTemplateTypeReference, emitted:TMap)
		If Not value Then Return ""
		Local result:String
		If value.elementType Then result :+ OrdinaryClassForwardDeclarations(value.elementType, emitted)
		For Local argument:TTemplateTypeReference = EachIn value.arguments
			result :+ OrdinaryClassForwardDeclarations(argument, emitted)
		Next
		If value.kind <> TEMPLATE_TYPE_NAMED Or value.runtimeKind <> TEMPLATE_RUNTIME_CLASS Or Not value.runtimeAbiName.length Then Return result
		Local key:String = value.runtimeAbiName.ToLower()
		If emitted.Contains(key) Then Return result
		emitted.Insert(key, value)
		Return result + "struct " + value.runtimeAbiName + "_obj;~n"
	End Function

	' A struct tag first introduced inside a C parameter list is scoped to
	' that prototype. Declare class tags before the table and call helpers
	' so both signatures refer to the same types.
	Function InterfaceClassForwardDeclarations:String(ir:TCompilerGenericSpecializationIr)
		Local result:String
		Local emittedOrdinaryClasses:TMap = New TMap
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			result :+ OrdinaryClassForwardDeclarations(genericMethod.returnType, emittedOrdinaryClasses)
			For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
				result :+ OrdinaryClassForwardDeclarations(parameter.semanticType, emittedOrdinaryClasses)
			Next
		Next
		For Local referencedClass:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If referencedClass.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_CLASS Then result :+ "struct " + referencedClass.readableAbiName + "_obj;~n"
		Next
		Return result
	End Function

	Function EmitEmbeddedInterfaceDeclarations:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local abiName:String = ir.specialization.readableAbiName
		Local guard:String = DeclarationGuard("pico_interface", abiName + "_methods")
		Local result:String = InterfaceClassForwardDeclarations(ir)
		Local emittedStructs:TMap = New TMap
		Local visitingStructs:TMap = New TMap
		For Local referencedStruct:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If referencedStruct.IsAbiReferenceOnly() Or referencedStruct.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT Then Continue
			Local referencedStructIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referencedStruct, diagnostics)
			If referencedStructIr Then result :+ EmitStructDeclarationTree(referencedStructIr, emittedStructs, visitingStructs, diagnostics)
		Next
		result :+ "#ifndef " + guard + "~n#define " + guard + "~n"
		result :+ "struct " + abiName + "_methods {~n"
		If Not ir.methods.length Then result :+ "    void *reserved;~n"
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			Local parameters:String = "BMXEmbeddedObject *"
			For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
				parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
			Next
			result :+ "    " + TGenericCTypes.CFunctionPointerDeclaration(genericMethod.returnType, genericMethod.slotName, parameters, ir) + ";~n"
		Next
		result :+ "};~n"
		result :+ "extern const BMXEmbeddedInterfaceDescriptor " + abiName + "_ifc;~n"
		result :+ "void " + abiName + "_register(void);~n"
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If genericMethod.interfaceMethodKind = TEMPLATE_INTERFACE_METHOD_DEFAULT Then
				Local defaultParameters:String = "BMXEmbeddedObject *self"
				For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
					defaultParameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
				Next
				result :+ TGenericCTypes.CFunctionDeclaration(genericMethod.returnType, genericMethod.abiName, defaultParameters, ir, "extern ") + ";~n"
			End If
			Local helperParameters:String = "BMXEmbeddedObject *receiver"
			For Local index:Int = 0 Until genericMethod.parameters.length
				helperParameters :+ ", " + TGenericCTypes.CValueDeclaration(genericMethod.parameters[index].semanticType, "bmx_arg" + index, ir, genericMethod.parameters[index].passingMode)
			Next
			result :+ TGenericCTypes.CFunctionDeclaration(genericMethod.returnType, InterfaceCallHelperName(ir.specialization, genericMethod), helperParameters, ir, "static inline ") + " {~n    "
			If Not TGenericCTypes.VoidType(genericMethod.returnType) Then result :+ "return "
			result :+ "((struct " + abiName + "_methods *)bmx_embedded_interface_methods((void *)receiver, &" + abiName + "_ifc, " + ir.methods.length + "))->" + genericMethod.slotName + "(receiver"
			For Local index:Int = 0 Until genericMethod.parameters.length
				result :+ ", bmx_arg" + index
			Next
			result :+ ");~n}~n"
		Next
		Return result + "#endif~n"
	End Function

	Function EmitReferencedCallDeclarations:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, emitted:TMap, diagnostics:TCompilerDiagnostic[] Var)
		If Not node Then Return ""
		Local result:String
		If node.kind = TEMPLATE_NODE_MEMBER And node.identity = "ordinary-field-address" And Not TGenericCTypes.EmbeddedTarget(ir) Then
			Local accessor:String = TCompilerAbiNamer.FieldAddressAbiName(node.referencedSymbol.overloadKey)
			If Not emitted.Contains(accessor) Then
				result :+ "extern void *" + accessor + "(BBOBJECT receiver);~n"
				emitted.Insert(accessor, node)
			End If
		End If
		If node.kind = TEMPLATE_NODE_MEMBER And node.identity = "ordinary-field-getter" Then
			If Not node.referencedSymbol Or Not node.referencedSymbol.overloadKey.length Or Not node.semanticType Or node.children.length <> 1 Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericOrdinaryFieldGetterRetainedLinkageResultType())]
			Else If Not emitted.Contains(node.referencedSymbol.overloadKey) Then
				result :+ "extern " + TGenericCTypes.CFunctionDeclaration(node.semanticType, node.referencedSymbol.overloadKey, "BBOBJECT receiver", ir) + ";~n"
				emitted.Insert(node.referencedSymbol.overloadKey, node)
			End If
		End If
		If node.kind = TEMPLATE_NODE_NAME And node.identity = "ordinary-callable-reference" Then
			If Not node.referencedSymbol Or Not node.referencedSymbol.overloadKey.length Or Not node.semanticType Or node.semanticType.kind <> TEMPLATE_TYPE_CALLABLE Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericOrdinaryCallableReferenceStableSignatureLinkageRecord())]
			Else If Not emitted.Contains(node.referencedSymbol.overloadKey) Then
				result :+ "extern " + TGenericCTypes.CType(node.semanticType.elementType, ir) + " " + node.referencedSymbol.overloadKey + "(" + TGenericCTypes.CallableCParameterList(node.semanticType, ir) + ");~n"
				emitted.Insert(node.referencedSymbol.overloadKey, node)
			End If
		End If
		If node.kind = TEMPLATE_NODE_DECLARATION And node.identity = "catch-parameter" And node.semanticType And node.semanticType.kind = TEMPLATE_TYPE_NAMED And node.semanticType.runtimeAbiName.length Then
			Local descriptorName:String = node.semanticType.runtimeAbiName
			If node.semanticType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Then descriptorName :+ "_ifc"
			If Not emitted.Contains(descriptorName) Then
				If node.semanticType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Then
					result :+ "extern const struct BBInterface " + descriptorName + ";~n"
				Else If node.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS Then
					result :+ "extern BBClass " + descriptorName + ";~n"
				End If
				emitted.Insert(descriptorName, node)
			End If
		End If
		If node.kind = TEMPLATE_NODE_NAME And node.identity = "ordinary-global" Then
			' ThreadedGlobal declarations inside a source generic currently bind
			' through the language model's Global namespace.  Their unqualified
			' symbol reference is nevertheless owned by the closed specialization;
			' do not publish an extern for the transient private-global ABI.
			Local specializationStatic:TCompilerGenericFieldIr = StaticFieldForUnqualifiedOrdinaryGlobal(node, ir)
			If specializationStatic Then
				' The specialization declaration emitted above is authoritative.
			Else If Not node.referencedSymbol Or Not node.referencedSymbol.overloadKey.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryGlobalDependencyStableLinkageIdentity(node.valueText))]
			Else If Not emitted.Contains(node.referencedSymbol.overloadKey) Then
				Local globalType:String = TGenericCTypes.CValueDeclaration(node.semanticType, node.referencedSymbol.overloadKey, ir)
				If Not globalType.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryGlobalDependencySupportedValueAbi(node.valueText))]
				Else
					result :+ "extern " + globalType + ";~n"
					emitted.Insert(node.referencedSymbol.overloadKey, node)
				End If
			End If
		End If
		If node.kind = TEMPLATE_NODE_CALL And node.children.length Then
			If node.identity = "closure-call" Then
				Local closureType:TTemplateTypeReference = node.children[0].semanticType
				If Not TCompilerGenericSpecializationLowerer.SupportedClosureType(closureType, ir) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3076", TBccMessages.GenericManagedClosureCallSupportedRetainedSignature())]
				Else
					Local helperName:String = TGenericCClosures.ClosureCallHelperName(closureType)
					If Not emitted.Contains(helperName) Then
						Local helperGuard:String = DeclarationGuard("closure-call", helperName)
						Local parameters:String = "BBClosure *closure"
						Local signatureParameters:String = "BBOBJECT environment"
						For Local index:Int = 0 Until closureType.arguments.length
							Local mode:Int = closureType.callableParameterModes[index]
							parameters :+ ", " + TGenericCTypes.CValueDeclaration(closureType.arguments[index], "bmx_arg" + index, ir, mode)
							signatureParameters :+ ", " + TGenericCTypes.CValueDeclaration(closureType.arguments[index], "bmx_arg" + index, ir, mode)
						Next
						Local declaration:String = TGenericCTypes.CFunctionDeclaration(closureType.elementType, helperName, parameters, ir, "static inline ") + " {~n"
						declaration :+ "    union { BBFuncPtr source; " + TGenericCTypes.CFunctionPointerDeclaration(closureType.elementType, "target", signatureParameters, ir) + "; } invoke;~n"
						declaration :+ "    if ((BBOBJECT)closure == (BBOBJECT)&bbNullObject) brl_blitz_NullFunctionError();~n"
						declaration :+ "    invoke.source = closure->invoke;~n    "
						If Not TGenericCTypes.VoidType(closureType.elementType) Then declaration :+ "return "
						declaration :+ "invoke.target(closure->environment"
						For Local index:Int = 0 Until closureType.arguments.length
							declaration :+ ", bmx_arg" + index
						Next
						result :+ "#ifndef " + helperGuard + "~n#define " + helperGuard + "~n"
						result :+ declaration + ");~n}~n#endif~n"
						emitted.Insert(helperName, node)
					End If
				End If
			End If
			If node.identity = "ordinary-interface-call" And node.referencedSymbol And node.referencedSymbol.overloadKey.length Then
				Local descriptorName:String = node.referencedSymbol.overloadKey + "_ifc"
				If Not emitted.Contains(descriptorName) Then
					If TGenericCTypes.EmbeddedTarget(ir) Then result :+ "static const BMXEmbeddedInterfaceDescriptor " + descriptorName + " = { " + TGenericCTypes.CQuoted(node.valueText) + ", " + TGenericCTypes.CQuoted(node.referencedSymbol.overloadKey) + " };~n" Else result :+ "extern const struct BBInterface " + descriptorName + ";~n"
					emitted.Insert(descriptorName, node)
				End If
				Local helperName:String = OrdinaryInterfaceHelperName(node)
				If helperName.length And Not emitted.Contains(helperName) Then
					Local returnType:String = TGenericCTypes.CType(node.semanticType, ir)
					If Not returnType.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceOperationSupportedClosedReturnAbi(node.valueText))]
					Else
						Local declarationParameters:String
						Local signatureParameters:String
						If TGenericCTypes.EmbeddedTarget(ir) Then
							declarationParameters = "BMXEmbeddedObject *receiver"
							signatureParameters = "BMXEmbeddedObject *"
						Else
							declarationParameters = "BBOBJECT receiver"
							signatureParameters = "BBOBJECT"
						End If
						Local supportedArguments:Int = True
						For Local index:Int = 1 Until node.children.length
							Local passingMode:Int = PARAMETER_PASS_VALUE
							If node.children[index].kind = TEMPLATE_NODE_CONVERSION And (node.children[index].valueText = CONVERSION_VAR_REFERENCE Or node.children[index].valueText = CONVERSION_POINTER_TO_VAR_REFERENCE) Then passingMode = PARAMETER_PASS_VAR
							Local argumentType:String = TGenericCTypes.CValueDeclaration(node.children[index].semanticType, "", ir, passingMode)
							If Not argumentType.length Then
								diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceOperationArgumentSupportedClosedAbiType(node.valueText, index))]
								supportedArguments = False
								Exit
							End If
							declarationParameters :+ ", " + TGenericCTypes.CValueDeclaration(node.children[index].semanticType, "bmx_arg" + index, ir, passingMode)
							signatureParameters :+ ", " + argumentType
						Next
						If supportedArguments Then
							Local declaration:String = TGenericCTypes.CFunctionDeclaration(node.semanticType, helperName, declarationParameters, ir, "static inline ") + " {~n    "
							If Not TGenericCTypes.VoidType(node.semanticType) Then declaration :+ "return "
							If TGenericCTypes.EmbeddedTarget(ir) Then
								declaration :+ "((" + TGenericCTypes.CFunctionPointerDeclaration(node.semanticType, "", signatureParameters, ir) + ")bmx_embedded_interface_methods((void *)receiver, &" + descriptorName + ", " + (node.runtimeDispatchIndex + 1) + ")[" + node.runtimeDispatchIndex + "])(receiver"
							Else
								declaration :+ "((" + TGenericCTypes.CFunctionPointerDeclaration(node.semanticType, "", signatureParameters, ir) + ")((void **)bbObjectInterface(receiver, (BBINTERFACE)&" + descriptorName + "))[" + node.runtimeDispatchIndex + "])(receiver"
							End If
							For Local index:Int = 1 Until node.children.length
								declaration :+ ", bmx_arg" + index
							Next
							result :+ declaration + ");~n}~n"
							emitted.Insert(helperName, node)
						End If
					End If
				End If
			Else If node.children[0].kind = TEMPLATE_NODE_BLOCK And node.children[0].valueText = "ordinary-routine-signature" Then
				If Not node.referencedSymbol Or Not node.referencedSymbol.overloadKey.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryRoutineDependencyStableLinkageIdentity(node.valueText))]
				Else If Not emitted.Contains(node.referencedSymbol.overloadKey) Then
					Local signature:TGenericTemplateNode = node.children[0]
					If signature.identity.length Then
						Local nativeDeclaration:String = TCompilerNativeDeclaration.Declaration(signature.identity)
						If Not nativeDeclaration.length Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericNativeRoutineDependencyValidRetainedCDeclaration(node.valueText))]
						Else If Not signature.identity.Trim().EndsWith("!") Then
							result :+ nativeDeclaration + ";~n"
						End If
						emitted.Insert(node.referencedSymbol.overloadKey, node)
					Else
						Local returnType:String = TGenericCTypes.CType(node.semanticType, ir)
						If Not returnType.length Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryRoutineDependencySupportedReturnAbi(node.valueText))]
						Else
							Local parameters:String
							If Not signature.children.length Then
								parameters :+ "void"
							Else
								Local supportedParameters:Int = True
								For Local index:Int = 0 Until signature.children.length
									If index Then parameters :+ ", "
									Local parameter:TGenericTemplateNode = signature.children[index]
									Local parameterType:String = TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, Int(parameter.valueText))
									If parameter.valueText = "ordinary-struct-receiver" And parameter.semanticType And parameter.semanticType.runtimeKind = TEMPLATE_RUNTIME_STRUCT And parameterType.length Then
										parameters :+ parameterType + " *"
									Else If Not parameterType.length Or (Int(parameter.valueText) <> PARAMETER_PASS_VALUE And Int(parameter.valueText) <> PARAMETER_PASS_VAR) Then
										diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryRoutineDependencyParameterSupportedValueVarAbi(node.valueText, index))]
										supportedParameters = False
									Else
										parameters :+ parameterType
									End If
								Next
								If Not supportedParameters Then parameters = ""
							End If
							If parameters.length Then
								result :+ TGenericCTypes.CFunctionDeclaration(node.semanticType, node.referencedSymbol.overloadKey, parameters, ir) + ";~n"
								emitted.Insert(node.referencedSymbol.overloadKey, node)
							End If
						End If
					End If
				End If
			Else If node.children[0].kind = TEMPLATE_NODE_BLOCK And node.children[0].valueText = "runtime-header-routine" Then
				' The authoritative prototype is already supplied by blitz.h.
			End If
			Local receiver:TGenericTemplateNode = node.children[0]
			Local target:TGenericSpecializationNode
			Local localRoutineMarker:Int = receiver And receiver.kind = TEMPLATE_NODE_BLOCK And (receiver.valueText = "local-routine-signature" Or receiver.valueText = "local-routine-reference")
			If receiver And Not localRoutineMarker Then target = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(receiver.semanticType, ir)
			If target And target.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_INTERFACE And Not (receiver.kind = TEMPLATE_NODE_SELF And receiver.valueText = "self") And receiver.valueText <> "eachin-protocol-receiver" Then
				Local targetMethod:TCompilerGenericMethodIr = TypeOperation(target, node, ir, diagnostics)
				Local functionName:String
				If targetMethod Then functionName = targetMethod.abiName
				If Not emitted.Contains(functionName) Then
					Local returnType:String = TGenericCTypes.CType(node.semanticType, ir)
					If Not targetMethod Then
						' TypeOperation supplied the precise diagnostic.
					Else If Not returnType.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3027", TBccMessages.GenericReferencedGenericCallSupportedReturnAbi(node.valueText))]
					Else
						Local methodOwner:TGenericSpecializationNode = targetMethod.declaringSpecialization
						If Not methodOwner Then methodOwner = target
						Local parameters:String
						If Not targetMethod.isStatic And Not targetMethod.isTypeFunction Then
							If targetMethod.receiverIsStruct Then parameters = "struct " + methodOwner.readableAbiName + " *" Else parameters = "struct " + methodOwner.readableAbiName + "_obj *"
						End If
						Local supportedArguments:Int = True
						For Local index:Int = 0 Until targetMethod.parameters.length
							Local argumentType:String = TGenericCTypes.CValueDeclaration(targetMethod.parameters[index].semanticType, "", ir, targetMethod.parameters[index].passingMode)
							If Not argumentType.length Then
								diagnostics :+ [TCompilerDiagnostic.Create("BMXC3027", TBccMessages.GenericReferencedGenericCallArgumentSupportedAbi(node.valueText, (index + 1)))]
								supportedArguments = False
							Else
								If parameters.length Then parameters :+ ", "
								parameters :+ argumentType
							End If
						Next
						If supportedArguments Then
							If Not parameters.length Then parameters = "void"
							result :+ TGenericCTypes.CFunctionDeclaration(targetMethod.returnType, functionName, parameters, ir) + ";~n"
							emitted.Insert(functionName, node)
						End If
					End If
				End If
			End If
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			result :+ EmitReferencedCallDeclarations(child, ir, emitted, diagnostics)
		Next
		Return result
	End Function

	Function MethodPointerDeclaration:String(irMethod:TCompilerGenericMethodIr, ownerName:String, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local cReturnType:String = TGenericCTypes.CType(irMethod.returnType, ir)
		If Not cReturnType.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3021", TBccMessages.GenericMethodCAbiType(irMethod.name))]
			cReturnType = "void"
		End If
		Local parameters:String
		If Not irMethod.isTypeFunction Then parameters = "struct " + ownerName + "_obj *"
		For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
			If parameters.length Then parameters :+ ", "
			parameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
		Next
		If Not parameters.length Then parameters = "void"
		Return TGenericCTypes.CFunctionPointerDeclaration(irMethod.returnType, irMethod.slotName, parameters, ir)
	End Function

	Function EmbeddedGenericFinalizerName:String(node:TGenericSpecializationNode)
		If Not node Then Return ""
		Return node.readableAbiName + "_finalize"
	End Function

	Function EmbeddedGenericTypeHasFinalizer:Int(ir:TCompilerGenericSpecializationIr)
		If Not ir Then Return False
		For Local genericMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If genericMethod.isDestructor Then Return True
		Next
		Return False
	End Function

	Function TypeConstructorParameters:String(constructor:TCompilerGenericMethodIr, ir:TCompilerGenericSpecializationIr, includeNames:Int)
		Local result:String
		For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
			Local parameterName:String
			If includeNames Then parameterName = TCompilerAbiNamer.Sanitize(parameter.name)
			result :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, parameterName, ir, parameter.passingMode)
		Next
		Return result
	End Function

	Function DynamicMethodDispatcher:Int(ir:TCompilerGenericSpecializationIr)
		If Not ir Or Not ir.routine Or Not ir.specialization Or Not ir.specialization.artifact Then Return False
		If ir.specialization.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then Return True
		Return ir.specialization.artifact.isMethod And Not ir.routine.body
	End Function

	Function DynamicDispatcherCallbackName:String(ir:TCompilerGenericSpecializationIr)
		Return ir.routine.abiName + "_dynamic_implementation"
	End Function

	Function DynamicDispatcherRegisterName:String(ir:TCompilerGenericSpecializationIr)
		Return ir.routine.abiName + "_register_dynamic"
	End Function

	Function RoutineReceiverCType:String(routine:TCompilerGenericMethodIr, ir:TCompilerGenericSpecializationIr)
		Local result:String = TGenericCTypes.CType(routine.receiverType, ir)
		If routine.receiverIsStruct And result.length Then result :+ " *"
		Return result
	End Function

	Function HasThreadedStaticFields:Int(ir:TCompilerGenericSpecializationIr)
		If Not ir Then Return False
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If staticField.isThreadedGlobal Then Return True
		Next
		Return False
	End Function

	Function ThreadInitializationName:String(ir:TCompilerGenericSpecializationIr)
		If Not ir Or Not ir.specialization Then Return ""
		Return ir.specialization.readableAbiName + "_thread_init"
	End Function

	Function StructConstructorParameterName:String(name:String)
		Return "bmx_ctor_" + TCompilerAbiNamer.Sanitize(name)
	End Function

	Function TypeOperation:TCompilerGenericMethodIr(typeNode:TGenericSpecializationNode, operation:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not typeNode Or Not operation Or Not operation.referencedSymbol Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericTypeOperationCanonicalSymbolicIdentity())]
			Return Null
		End If
		Local typeIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(typeNode, diagnostics)
		If Not typeIr Then Return Null
		Local result:TCompilerGenericMethodIr
		Local staticOperation:Int = operation.children.length And operation.children[0].kind = TEMPLATE_NODE_BLOCK And operation.children[0].valueText = "static-type-receiver"
		For Local candidateMethod:TCompilerGenericMethodIr = EachIn typeIr.methods
			If candidateMethod.name.ToLower() <> operation.valueText.ToLower() Then Continue
			If candidateMethod.isTypeFunction Then
				' A Type Function accepts either a Type qualifier or an object
				' qualifier. The latter retains virtual class-slot selection.
			Else If candidateMethod.isStatic <> staticOperation Then
				Continue
			End If
			If candidateMethod.parameters.length <> operation.children.length - 1 Or Not operation.semanticType Or candidateMethod.returnType.CanonicalName() <> operation.semanticType.CanonicalName() Then Continue
			Local signatureMatches:Int = True
			For Local parameterIndex:Int = 0 Until candidateMethod.parameters.length
				If Not operation.children[parameterIndex + 1].semanticType Or candidateMethod.parameters[parameterIndex].semanticType.CanonicalName() <> operation.children[parameterIndex + 1].semanticType.CanonicalName() Then
					signatureMatches = False
					Exit
				End If
			Next
			If Not signatureMatches Then Continue
			If result Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericTypeOperationAmbiguousSpecialization(operation.valueText))]
				Return Null
			End If
			result = candidateMethod
		Next
		If Not result Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericTypeOperationEmittedCanonicalClassSlot(operation.valueText))]
		Return result
	End Function

	Function OrdinaryInterfaceHelperName:String(operation:TGenericTemplateNode)
		If Not operation Or Not operation.referencedSymbol Or Not operation.referencedSymbol.overloadKey.length Or operation.runtimeDispatchIndex < 0 Then Return ""
		Return "bmx_ord_ifc_" + TCompilerAbiNamer.Sanitize(operation.referencedSymbol.overloadKey + "_" + operation.runtimeDispatchIndex + "_" + operation.valueText)
	End Function

	Function StaticFieldForUnqualifiedOrdinaryGlobal:TCompilerGenericFieldIr(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr)
		If Not node Or node.identity <> "ordinary-global" Or Not ir Then Return Null
		If node.referencedSymbol And node.referencedSymbol.qualifiedName.Contains(".") Then Return Null
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If staticField.name.ToLower() = node.valueText.ToLower() Then Return staticField
		Next
		Return Null
	End Function
End Type
