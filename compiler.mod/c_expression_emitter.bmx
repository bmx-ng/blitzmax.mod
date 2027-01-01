' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import BRL.Map
Import BRL.StringBuilder
Import BlitzMax.Language
Import "bcc_messages.generated.bmx"
Import "abi_naming.bmx"
Import "compiler_diagnostic.bmx"
Import "compiler_target_profile.bmx"
Import "ir_model.bmx"
Import "struct_comparison.bmx"

Type TCompilerCNativeStringScope
	Field names:String[] = New String[0]
	Field values:String[] = New String[0]

	Method Add:String(name:String, value:String)
		names :+ [name]
		values :+ [value]
		Return name
	End Method
End Type

Type TCompilerCCapturedExpression
	Field expression:String
	Field nativeStrings:TCompilerCNativeStringScope
End Type

' Scalar C99 emitter with two validation modes: a standalone `main` for backend
' tests and the real BlitzMax application-unit boundary consumed by brl.blitz
' and brl.appstub. Runtime object/string/layout emission remains a later slice.
Type TCompilerCExpressionEmitter Abstract
	Field diagnostics:TCompilerDiagnostic[] = New TCompilerDiagnostic[0]
	Field currentModule:TCompilerIrModule
	Field functionNames:TMap = New TMap
	Field globalNames:TMap = New TMap
	Field externalFunctionsById:TMap = New TMap
	Field externalGlobalsById:TMap = New TMap
	Field localNames:TMap = New TMap
	Field stringNames:TMap = New TMap
	Field enumTypes:TMap = New TMap
	Field enumsById:TMap = New TMap
	Field structTypes:TMap = New TMap
	Field structsById:TMap = New TMap
	Field structNames:TMap = New TMap
	Field structFieldNames:TMap = New TMap
	Field importedStructTypes:TMap = New TMap
	Field importedStructsById:TMap = New TMap
	Field importedStructRoutinesById:TMap = New TMap
	Field classTypes:TMap = New TMap
	Field classesById:TMap = New TMap
	Field importedClassTypes:TMap = New TMap
	Field importedClassesById:TMap = New TMap
	Field importedFieldsById:TMap = New TMap
	Field importedMethodsById:TMap = New TMap
	Field importedConstructorsById:TMap = New TMap
	Field interfaceTypes:TMap = New TMap
	Field opaqueInterfaceTypes:TMap = New TMap
	Field interfacesById:TMap = New TMap
	Field classNames:TMap = New TMap
	Field objectNames:TMap = New TMap
	Field descriptorNames:TMap = New TMap
	Field constructorNames:TMap = New TMap
	Field fieldNames:TMap = New TMap
	Field currentIsMain:Int
	Field runtimeTypes:Int
	Field temporaryTypes:TMap = New TMap
	Field temporaryAddressValues:TMap = New TMap
	Field temporarySources:TMap = New TMap
	Field temporaryCallableReturns:TMap = New TMap
	Field temporaryCallableParameters:TMap = New TMap
	Field temporaryCallableConventions:TMap = New TMap
	Field temporaryNativeCallableAbiNames:TMap = New TMap
	Field temporaryOrder:String[] = New String[0]
	Field preparedTemporaryValues:TMap = New TMap
	Field currentDebugInstrumentation:Int
	Field currentCoverageInstrumentation:Int
	Field currentDebugScope:TCompilerIrDebugScope
	Field debugStatementIndex:Int
	Field debugScopeDepth:Int
	Field predeclaredDebugLocals:TMap = New TMap
	Field loopContinueDebugDepths:TMap = New TMap
	Field loopExitDebugDepths:TMap = New TMap
	Field cleanupResourceDebugDepths:TMap = New TMap
	Field cleanupFinallyDebugDepths:TMap = New TMap
	Field currentReturnType:String
	Field currentCallableReturnType:String
	Field currentCallableReturnParameters:TCompilerIrParameter[] = New TCompilerIrParameter[0]
	Field currentCallableReturnCallingConvention:String = "c"
	Field currentRoutine:TCompilerIrFunction
	Field lpCallers:String[] = New String[0]
	Field lpCallees:String[] = New String[0]
	Field lpChecked:String[] = New String[0]
	Field currentIteratorFactory:TCompilerIrFunction
	Field currentIteratorStateClass:TCompilerIrClass
	Field currentIteratorReceiverName:String
	Field nextCleanupReturnId:Int
	Field nextTryFinallyId:Int
	Field nextNativeStringId:Int
	Field nativeStringScope:TCompilerCNativeStringScope
	Field allVariables:TCompilerIrVariableDeclaration[] = New TCompilerIrVariableDeclaration[0]
	Field picoRootLocals:TMap = New TMap
	Field picoRootLocalOrder:TCompilerIrVariableDeclaration[] = New TCompilerIrVariableDeclaration[0]
	Field gdbLocalNameCounts:TMap = New TMap
	Field gdbReservedNames:TMap = New TMap
	Field gdbLocalAliases:TMap = New TMap
	Field currentEmbeddedRootFrame:Int
	Field stableStaticArraySymbols:TMap = New TMap
	' Some EachIn elements and iterators remain C locals outside root slots.
	' Nested loops must not park while one of those values is live.
	Field embeddedUnrootedScopeDepth:Int
	Field statementOutputBuilders:TStringBuilder[] = New TStringBuilder[0]
	Field statementOutputDepth:Int

	Method EmbeddedStringTypes:Int()
		Return Not runtimeTypes And currentModule And CompilerEmbeddedTarget(currentModule.targetPlatform)
	End Method

	Method EmbeddedArrayTypes:Int()
		Return EmbeddedStringTypes()
	End Method

	Method EmbeddedObjectTypes:Int()
		Return EmbeddedStringTypes()
	End Method

	Method EmbeddedStringRuntimeFunctionName:String(externalFunction:TCompilerIrExternalFunction)
		If Not EmbeddedStringTypes() Or Not externalFunction Then Return ""
		Local abiName:String = externalFunction.implementationAbiName
		If Not abiName.length Then abiName = externalFunction.abiName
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
	End Method

	Method EmbeddedDesktopStringFunction:Int(externalFunction:TCompilerIrExternalFunction)
		If Not EmbeddedStringTypes() Or Not externalFunction Then Return False
		Local abiName:String = externalFunction.implementationAbiName
		If Not abiName.length Then abiName = externalFunction.abiName
		Return abiName.StartsWith("bbString")
	End Method

	Method EmbeddedArrayElementSupported:Int(typeName:String)
		If typeName.Trim().ToLower().EndsWith(" ptr") Then Return True
		Select typeName.Trim().ToLower()
			Case "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t", "wparam", "lparam", "float", "double", "float64"
				Return True
		End Select
		Local normalized:String = typeName.Trim().ToLower()
		Local irEnum:TCompilerIrEnum = TCompilerIrEnum(enumTypes.ValueForKey(normalized))
		If irEnum Then Return EmbeddedArrayElementSupported(irEnum.underlyingType)
		Local irStruct:TCompilerIrStruct = TCompilerIrStruct(structTypes.ValueForKey(normalized))
		If irStruct Then Return EmbeddedPlainStructSupported(irStruct)
		Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructTypes.ValueForKey(normalized))
		If importedStruct Then Return EmbeddedPlainImportedStructSupported(importedStruct)
		Return normalized = "string" Or EmbeddedObjectStorageType(typeName)
	End Method

	Method EmbeddedPlainStructSupported:Int(irStruct:TCompilerIrStruct)
		If Not irStruct Then Return False
		For Local irField:TCompilerIrStructField = EachIn irStruct.fields
			If irField.callableReturnType.length Then Return False
			If irField.isStaticArray Then
				If irField.staticArrayStructId.length Then
					If Not EmbeddedPlainStructSupported(StructById(irField.staticArrayStructId)) Then Return False
			Else If irField.staticArrayImportedStructId.length Then
					Local importedStatic:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(irField.staticArrayImportedStructId))
					If Not EmbeddedPlainImportedStructSupported(importedStatic) Then Return False
				Else If Not EmbeddedArrayElementSupported(irField.staticArrayElementType) Then
					Return False
				End If
			Else If irField.structId.length Then
				If Not EmbeddedPlainStructSupported(StructById(irField.structId)) Then Return False
			Else If irField.importedStructId.length Then
				Local imported:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(irField.importedStructId))
				If Not EmbeddedPlainImportedStructSupported(imported) Then Return False
			Else If Not EmbeddedArrayElementSupported(irField.semanticType) And Not EmbeddedArrayStorageType(irField.semanticType) And Not irField.semanticType.Trim().ToLower().EndsWith(" ptr") Then
				Return False
			End If
		Next
		Return True
	End Method

	Method EmbeddedPlainImportedStructSupported:Int(importedStruct:TCompilerIrImportedStruct)
		If Not importedStruct Then Return False
		For Local importedField:TCompilerIrImportedField = EachIn importedStruct.fields
			If importedField.callableReturnType.length Then Return False
			If importedField.isStaticArray Then
				If importedField.staticArrayImportedStructId.length Then
					Local staticImported:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(importedField.staticArrayImportedStructId))
					If Not EmbeddedPlainImportedStructSupported(staticImported) Then Return False
				Else If importedField.staticArrayStructId.length Then
					If Not EmbeddedPlainStructSupported(StructById(importedField.staticArrayStructId)) Then Return False
				Else If Not EmbeddedArrayElementSupported(importedField.staticArrayElementType) Then
					Return False
				End If
			Else If importedField.importedStructId.length Then
				Local nestedImported:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(importedField.importedStructId))
				If Not EmbeddedPlainImportedStructSupported(nestedImported) Then Return False
			Else If importedField.structId.length Then
				If Not EmbeddedPlainStructSupported(StructById(importedField.structId)) Then Return False
			Else If Not IsManagedCReferenceType(importedField.semanticType) And Not EmbeddedArrayElementSupported(importedField.semanticType) And Not importedField.semanticType.Trim().ToLower().EndsWith(" ptr") Then
				Return False
			End If
		Next
		Return True
	End Method

	Method EmbeddedArrayStorageType:Int(typeName:String)
		Return typeName.Trim().ToLower().EndsWith("]")
	End Method

	Method EmbeddedArrayElementKind:String(typeName:String)
		Local normalized:String = typeName.Trim().ToLower()
		If normalized = "string" Then Return "BMX_EMBEDDED_ARRAY_ELEMENT_STRING"
		If EmbeddedObjectStorageType(typeName) Then Return "BMX_EMBEDDED_ARRAY_ELEMENT_OBJECT"
		Return "BMX_EMBEDDED_ARRAY_ELEMENT_VALUE"
	End Method

	Method EmbeddedObjectStorageType:Int(typeName:String)
		Local normalized:String = typeName.Trim().ToLower()
		If normalized.StartsWith("closure<") Or normalized = "object" Or classTypes.Contains(normalized) Or interfaceTypes.Contains(normalized) Then Return True
		Local importedClass:TCompilerIrImportedClass = TCompilerIrImportedClass(importedClassTypes.ValueForKey(normalized))
		Return importedClass And importedClass.abiName.length > 0
	End Method

	Method EmbeddedGcRootStorageType:Int(typeName:String)
		Return typeName.Trim().ToLower() = "__pico_exception" Or typeName.Trim().ToLower() = "string" Or EmbeddedObjectStorageType(typeName) Or EmbeddedArrayStorageType(typeName) Or EmbeddedManagedStructType(typeName)
	End Method

	Method EmbeddedManagedStructType:Int(typeName:String)
		Local irStruct:TCompilerIrStruct = TCompilerIrStruct(structTypes.ValueForKey(typeName.Trim().ToLower()))
		If irStruct Then Return irStruct.containsManagedReferences And EmbeddedPlainStructSupported(irStruct)
		Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructTypes.ValueForKey(typeName.Trim().ToLower()))
		Return importedStruct And importedStruct.containsManagedReferences And EmbeddedPlainImportedStructSupported(importedStruct)
	End Method

	Method EmbeddedTypeDescriptorName:String(irClass:TCompilerIrClass)
		Return "bmx_embedded_type_" + SafeIdentifier(irClass.classId + "_" + irClass.name)
	End Method

	Method EmbeddedImportedTypeDescriptorName:String(importedClass:TCompilerIrImportedClass)
		Return "bmx_embedded_imported_type_" + SafeIdentifier(importedClass.importedClassId + "_" + importedClass.name)
	End Method

	Method EmbeddedEnumDescriptorName:String(irEnum:TCompilerIrEnum)
		Return "bmx_embedded_enum_" + SafeIdentifier(irEnum.enumId + "_" + irEnum.name)
	End Method

	Method EmbeddedStructDescriptorName:String(irStruct:TCompilerIrStruct)
		If Not irStruct Then Return ""
		Return EmbeddedPublishedStructDescriptorName(StructName(irStruct.structId))
	End Method

	Method EmbeddedPublishedStructDescriptorName:String(abiName:String)
		Return SafeIdentifier(abiName) + "_pico_value_descriptor"
	End Method

	Method EmbeddedImportedStructDescriptorName:String(importedStruct:TCompilerIrImportedStruct)
		Return "bmx_embedded_imported_value_" + SafeIdentifier(importedStruct.importedStructId + "_" + importedStruct.name)
	End Method

	Method EmbeddedInterfaceDescriptorName:String(irInterface:TCompilerIrInterface)
		Return "bmx_embedded_interface_" + SafeIdentifier(irInterface.interfaceId + "_" + irInterface.name)
	End Method

	Method EmbeddedInterfaceDescriptorAvailable:Int(irInterface:TCompilerIrInterface)
		If Not irInterface Or irInterface.isExternInterface Then Return False
		Return Not irInterface.isImported Or irInterface.abiName.length > 0
	End Method

	Method EmbeddedClassSlotIndex:Int(irClass:TCompilerIrClass, slotId:String)
		If Not irClass Then Return -1
		For Local index:Int = 0 Until irClass.functionSlots.length
			If irClass.functionSlots[index].slotId = slotId Then Return index
		Next
		Return -1
	End Method

	Method EmbeddedImportedClassSlotIndex:Int(importedClass:TCompilerIrImportedClass, slotId:String)
		If Not importedClass Then Return -1
		Local importedMethod:TCompilerIrImportedMethod = ImportedMethodById(slotId)
		For Local index:Int = 0 Until importedClass.functionSlots.length
			Local slot:TCompilerIrClassFunctionSlot = importedClass.functionSlots[index]
			If slot.slotId = slotId Or slot.functionId = slotId Then Return index
			If importedMethod And slot.slotName.length And slot.slotName = importedMethod.slotName Then Return index
		Next
		Return -1
	End Method

	Method EmbeddedSlotFunctionPointerType:String(slot:TCompilerIrClassFunctionSlot)
		If Not slot Then Return ""
		Local parameters:String
		If slot.isMethod Then
			Local receiverClass:TCompilerIrClass = ClassById(slot.receiverClassId)
			If Not receiverClass Then receiverClass = ClassById(slot.declaringClassId)
			If receiverClass Then
				parameters = "struct " + ObjectName(receiverClass.classId) + " *"
			Else
				Local importedReceiver:TCompilerIrImportedClass = ImportedClassById(slot.receiverImportedClassId)
				If Not importedReceiver Then importedReceiver = ImportedClassById(slot.declaringImportedClassId)
				If Not importedReceiver Then Return ""
				parameters = "struct " + importedReceiver.abiName + "_obj *"
			End If
		End If
		For Local parameter:TCompilerIrParameter = EachIn slot.parameters
			If parameters.length Then parameters :+ ", "
			parameters :+ CParameterType(parameter, slot.source)
		Next
		If Not parameters.length Then parameters = "void"
		Return CFunctionPointerDeclaration(slot.returnType, slot.callableReturnType, slot.callableReturnParameters, "", parameters, slot.source, slot.callingConvention, slot.callableReturnCallingConvention)
	End Method

	Method EmbeddedInterfaceFunctionPointerType:String(interfaceMethod:TCompilerIrInterfaceMethod)
		If Not interfaceMethod Then Return ""
		Local parameters:String = "BMXEmbeddedObject *"
		For Local parameter:TCompilerIrParameter = EachIn interfaceMethod.parameters
			parameters :+ ", " + CParameterType(parameter, interfaceMethod.source)
		Next
		Return CFunctionPointerDeclaration(interfaceMethod.returnType, interfaceMethod.callableReturnType, interfaceMethod.callableReturnParameters, "", parameters, interfaceMethod.source, interfaceMethod.callingConvention, interfaceMethod.callableReturnCallingConvention)
	End Method

	Function ClosureLiteralName:String(literalId:String)
		Return "bmx_closure_" + SafeIdentifier(literalId)
	End Function

	Method EmbeddedObjectCompareName:String(irClass:TCompilerIrClass)
		Return "bmx_embedded_compare_" + SafeIdentifier(irClass.classId + "_" + irClass.name)
	End Method

	Method EmbeddedObjectToStringName:String(irClass:TCompilerIrClass)
		Return "bmx_embedded_to_string_" + SafeIdentifier(irClass.classId + "_" + irClass.name)
	End Method

	Method EmbeddedObjectHashCodeName:String(irClass:TCompilerIrClass)
		Return "bmx_embedded_hash_code_" + SafeIdentifier(irClass.classId + "_" + irClass.name)
	End Method

	Method EmbeddedObjectSendMessageName:String(irClass:TCompilerIrClass)
		Return "bmx_embedded_send_message_" + SafeIdentifier(irClass.classId + "_" + irClass.name)
	End Method

	Method EmbeddedObjectEqualsName:String(irClass:TCompilerIrClass)
		Return "bmx_embedded_equals_" + SafeIdentifier(irClass.classId + "_" + irClass.name)
	End Method

	Method EmbeddedDefaultObjectNewName:String(irClass:TCompilerIrClass)
		If irClass And (irClass.isPublished Or irClass.hasStableLocalAbi) And irClass.abiName.length Then Return "_" + irClass.abiName + "_New_ObjectNew"
		Return "bmx_embedded_new_" + SafeIdentifier(irClass.classId + "_" + irClass.name)
	End Method

	Method ComparisonStructTag:String(typeName:String)
		Local localStruct:TCompilerIrStruct = TCompilerIrStruct(structTypes.ValueForKey(typeName.ToLower()))
		If localStruct Then Return StructName(localStruct.structId)
		Local imported:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructTypes.ValueForKey(typeName.ToLower()))
		If imported Then Return imported.abiName
		Return ""
	End Method

	Method PublishedStructArrayNewName:String(abiName:String)
		Return "bbArrayNew1DStruct_" + abiName
	End Method

	Method PublishedStructArraySliceName:String(abiName:String)
		Return "bbArraySliceStruct_" + abiName
	End Method

	Method StructArrayInitializerName:String(structId:String, importedStructId:String)
		If importedStructId.length Then Return "bmx_imported_struct_array_init_" + SafeIdentifier(importedStructId)
		Return "bmx_struct_array_init_" + SafeIdentifier(structId)
	End Method

	Method IsManagedCReferenceType:Int(typeName:String)
		Local normalized:String = typeName.ToLower()
		If normalized.StartsWith("closure<") Then Return True
		If normalized = "string" Or normalized = "object" Or normalized.EndsWith("]") Then Return True
		If interfaceTypes.Contains(normalized) Or opaqueInterfaceTypes.Contains(normalized) Or classTypes.Contains(normalized) Or importedClassTypes.Contains(normalized) Then Return True
		Return False
	End Method

	Function LegacySlotName:String(name:String)
		Select name.ToLower()
			Case "*" Return "_mul"
			Case "/" Return "_div"
			Case "+" Return "_add"
			Case "-" Return "_sub"
			Case "&" Return "_and"
			Case "|" Return "_or"
			Case "~~", "~~~~" Return "_xor"
			Case "^" Return "_pow"
			Case ":*" Return "_muleq"
			Case ":/" Return "_diveq"
			Case ":+" Return "_addeq"
			Case ":-" Return "_subeq"
			Case ":&" Return "_andeq"
			Case ":|" Return "_oreq"
			Case ":~~", ":~~~~" Return "_xoreq"
			Case ":^" Return "_poweq"
			Case ":=" Return "_assign"
			Case "<" Return "_lt"
			Case "<=" Return "_le"
			Case ">" Return "_gt"
			Case ">=" Return "_ge"
			Case "=" Return "_eq"
			Case "<>" Return "_ne"
			Case "mod" Return "_mod"
			Case "shl" Return "_shl"
			Case "shr" Return "_shr"
			Case ":mod" Return "_modeq"
			Case ":shl" Return "_shleq"
			Case ":shr" Return "_shreq"
			Case "[]" Return "_iget"
			Case "[]=" Return "_iset"
		End Select
		Return SafeIdentifier(name)
	End Function

	Method ClassFunctionSlotName:String(slot:TCompilerIrClassFunctionSlot)
		If slot.slotName.length Then Return slot.slotName
		Local prefix:String = "f_"
		If slot.isMethod Then prefix = "m_"
		Return prefix + SafeIdentifier(slot.slotId + "_" + LegacySlotName(slot.name))
	End Method

	Method InterfaceReceiverType:String(irInterface:TCompilerIrInterface)
		If irInterface And irInterface.isExternInterface Then Return NativeInterfaceReceiverType(irInterface)
		' Imported canonical generic Interface layouts are owned by their
		' specialization units.  Their slots use the erased object receiver so
		' unrelated implementing specializations share one callable ABI.
		If irInterface And irInterface.isImported And Not irInterface.methodsLayoutOwnedExternally Then Return "BBOBJECT"
		If irInterface And irInterface.abiName.length And irInterface.methodsAbiName = irInterface.abiName + "_methods" Then Return "struct " + irInterface.abiName + "_obj *"
		Return "BBOBJECT"
	End Method

	Method NativeInterfaceReceiverType:String(irInterface:TCompilerIrInterface)
		If irInterface And irInterface.abiName.length Then Return "struct " + irInterface.abiName + " *"
		Return "void *"
	End Method

	Method InterfaceMethodName:String(interfaceMethod:TCompilerIrInterfaceMethod)
		If Not interfaceMethod Then Return "bmx_missing_interface_method"
		Local irInterface:TCompilerIrInterface = InterfaceById(interfaceMethod.declaringInterfaceId)
		If irInterface And irInterface.isExternInterface Then
			If interfaceMethod.abiName.length Then Return interfaceMethod.abiName
			Return interfaceMethod.name
		End If
		If interfaceMethod And interfaceMethod.slotAbiName.length Then Return interfaceMethod.slotAbiName
		If irInterface And irInterface.methodsAbiName.length Then Return interfaceMethod.slotId
		Return "m_" + SafeIdentifier(interfaceMethod.slotId + "_" + interfaceMethod.name)
	End Method

	Method InterfaceMethodsName:String(interfaceId:String)
		Local irInterface:TCompilerIrInterface = InterfaceById(interfaceId)
		If irInterface And irInterface.methodsAbiName.length Then Return irInterface.methodsAbiName
		Local suffix:String = interfaceId
		If irInterface Then suffix :+ "_" + irInterface.name
		Return "BCC2_InterfaceMethods_" + SafeIdentifier(suffix)
	End Method

	Method InterfaceDescriptorName:String(interfaceId:String)
		Local irInterface:TCompilerIrInterface = InterfaceById(interfaceId)
		If irInterface And irInterface.abiName.length Then Return irInterface.abiName + "_ifc"
		Local suffix:String = interfaceId
		If irInterface Then suffix :+ "_" + irInterface.name
		Return "bmx_interface_" + SafeIdentifier(suffix)
	End Method

	Method CDefaultValue:String(typeName:String)
		Local normalized:String = typeName.ToLower()
		If normalized = "__pico_exception" Then Return "((BMXEmbeddedException){ 0, BMX_EMBEDDED_EXCEPTION_NONE, 0 })"
		If normalized.EndsWith("]") And EmbeddedArrayTypes() Then Return "&bmx_embedded_empty_array"
		If normalized.EndsWith("]") Then Return "&bbEmptyArray"
		If normalized.StartsWith("closure<") And EmbeddedObjectTypes() Then Return "((BMXEmbeddedClosure *)&bmx_embedded_null_object)"
		If normalized.StartsWith("closure<") Then Return "((BBClosure *)&bbNullObject)"
		Local irStruct:TCompilerIrStruct = TCompilerIrStruct(structTypes.ValueForKey(normalized))
		If irStruct Then Return "((struct " + StructName(irStruct.structId) + "){0})"
		Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructTypes.ValueForKey(normalized))
		If importedStruct Then Return "((struct " + importedStruct.abiName + "){0})"
		If normalized = "string" And EmbeddedStringTypes() Then Return "&bmx_embedded_empty_string"
		If normalized = "string" Then Return "&bbEmptyString"
		Local irInterface:TCompilerIrInterface = TCompilerIrInterface(interfaceTypes.ValueForKey(normalized))
		If irInterface And irInterface.isExternInterface Then Return "0"
		If (irInterface Or opaqueInterfaceTypes.Contains(normalized)) And EmbeddedObjectTypes() Then Return "((BMXEmbeddedObject *)&bmx_embedded_null_object)"
		If irInterface Or opaqueInterfaceTypes.Contains(normalized) Then Return "((BBOBJECT)&bbNullObject)"
		Local irClass:TCompilerIrClass = TCompilerIrClass(classTypes.ValueForKey(normalized))
		If irClass And EmbeddedObjectTypes() Then Return "((struct " + ObjectName(irClass.classId) + " *)&bmx_embedded_null_object)"
		If irClass Then Return "((struct " + ObjectName(irClass.classId) + " *)&bbNullObject)"
		Local importedClass:TCompilerIrImportedClass = TCompilerIrImportedClass(importedClassTypes.ValueForKey(normalized))
		If importedClass And importedClass.abiName = "bbObjectClass" And EmbeddedObjectTypes() Then Return "(&bmx_embedded_null_object)"
		If importedClass And importedClass.abiName = "bbObjectClass" Then Return "((BBOBJECT)&bbNullObject)"
		If importedClass And EmbeddedObjectTypes() Then Return "((struct " + importedClass.abiName + "_obj *)&bmx_embedded_null_object)"
		If importedClass Then Return "((struct " + importedClass.abiName + "_obj *)&bbNullObject)"
		If normalized = "object" And EmbeddedObjectTypes() Then Return "(&bmx_embedded_null_object)"
		If normalized = "object" Then Return "((BBOBJECT)&bbNullObject)"
		Return "0"
	End Method

	Function HasNativeStringParameters:Int(externalFunction:TCompilerIrExternalFunction)
		If Not externalFunction Then Return False
		For Local parameter:TCompilerIrParameter = EachIn externalFunction.parameters
			If parameter.nativeStringEncoding <> NATIVE_STRING_NONE Then Return True
		Next
		Return False
	End Function

	Function NeedsNativeStringWrapper:Int(externalFunction:TCompilerIrExternalFunction)
		Return externalFunction And (HasNativeStringParameters(externalFunction) Or externalFunction.nativeStringReturnEncoding <> NATIVE_STRING_NONE)
	End Function

	Method DebugSafetyEnabled:Int()
		Return runtimeTypes And currentDebugInstrumentation
	End Method

	Method DebugObjectReceiver:String(receiver:String, semanticType:String, source:TCompilerSourceLocation)
		If EmbeddedObjectTypes() Then
			If currentDebugInstrumentation Or (currentModule And currentModule.gdbDebug) Then Return "((" + CType(semanticType, source) + ")bmx_embedded_object_assert((void *)" + receiver + "))"
			If currentRoutine And currentRoutine.receiver And receiver = LocalName(currentRoutine.receiver.symbolId, currentRoutine.receiver.name) Then Return receiver
			Return "((" + CType(semanticType, source) + ")bmx_embedded_object_not_null((void *)" + receiver + "))"
		End If
		If Not DebugSafetyEnabled() Then Return receiver
		Return "((" + CType(semanticType, source) + ")bbNullObjectTest((BBObject *)" + receiver + "))"
	End Method

	Method DebugManagedValue:String(value:String, managedKind:Int, semanticType:String, source:TCompilerSourceLocation)
		If Not DebugSafetyEnabled() Then Return value
		Select managedKind
			Case IR_MANAGED_REFERENCE_STRING
				Return "bbManagedStringAssert((BBSTRING)" + value + ")"
			Case IR_MANAGED_REFERENCE_ARRAY
				Return "bbManagedArrayAssert((BBARRAY)" + value + ")"
			Case IR_MANAGED_REFERENCE_OBJECT, IR_MANAGED_REFERENCE_CLOSURE
				Return "((" + CType(semanticType, source) + ")bbManagedObjectAssert((BBOBJECT)" + value + "))"
		End Select
		Return value
	End Method

	Method EmitGdbLineDirective:String(source:TCompilerSourceLocation, indent:String)
		If Not currentModule Or Not currentModule.gdbDebug Or Not source Or Not source.path.length Or source.line <= 0 Then Return ""
		Return indent + "#line " + source.line + " " + CQuoted(source.path.Replace("\", "/")) + "~n"
	End Method

	Method IsLiteralZeroLengthArray:Int(arrayNew:TCompilerIrArrayNew)
		If Not arrayNew Or arrayNew.rank <> 1 Or arrayNew.dimensions.length <> 1 Then Return False
		Local dimension:TCompilerIrLiteral = TCompilerIrLiteral(arrayNew.dimensions[0])
		Return dimension And dimension.text = "0"
	End Method

	Method EmitExpression:String(expression:TCompilerIrExpression)
		If Not expression Then
			AddDiagnostic("BMXC2010", TBccMessages.CBackendIrExpressionUnavailable(), Null)
			Return "0"
		End If
		Local materialization:TCompilerIrMaterialize = TCompilerIrMaterialize(expression)
		If materialization Then
			RegisterTemporary(materialization)
			If preparedTemporaryValues.Contains(materialization.temporaryId) Then Return EmitExpression(materialization.expression)
			Return "((" + TemporaryName(materialization.temporaryId) + " = " + EmitExpression(materialization.value) + "), " + EmitExpression(materialization.expression) + ")"
		End If
		Local literal:TCompilerIrLiteral = TCompilerIrLiteral(expression)
		If literal Then
			If literal.stringLiteralId.length Then
				Local stringName:String = String(stringNames.ValueForKey(literal.stringLiteralId))
				If stringName.length And (runtimeTypes Or EmbeddedStringTypes()) Then Return stringName
				AddDiagnostic("BMXC2025", TBccMessages.CBackendManagedStringLiteralRequiresRuntimeBackend(), literal.source)
				Return "0"
			End If
			Local literalStruct:TCompilerIrStruct = TCompilerIrStruct(structTypes.ValueForKey(literal.semanticType.ToLower()))
			If literalStruct And literal.text.Trim() = "0" Then Return "((struct " + StructName(literalStruct.structId) + "){0})"
			Local literalImportedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructTypes.ValueForKey(literal.semanticType.ToLower()))
			If literalImportedStruct And literal.text.Trim() = "0" Then Return "((struct " + literalImportedStruct.abiName + "){0})"
			Local emittedLiteral:String = CLiteral(literal.text, literal.source)
			If literal.semanticType.Trim().ToLower() = "ulong" Then emittedLiteral :+ "ULL"
			Return emittedLiteral
		End If
		Local symbol:TCompilerIrSymbolReference = TCompilerIrSymbolReference(expression)
		If symbol Then
			Local symbolName:String = SymbolName(symbol.symbolId, symbol.name)
			If symbol.isByReference Then Return "(*" + symbolName + ")"
			Return symbolName
		End If
		Local address:TCompilerIrAddressOf = TCompilerIrAddressOf(expression)
		If address Then
			Local operandAddress:String = "(&" + EmitExpression(address.operand) + ")"
			If address.castStorageAddress Then
				Return "((" + CType(address.semanticType, address.source) + " *)" + operandAddress + ")"
			End If
			Return operandAddress
		End If
		Local pointerTruth:TCompilerIrPointerTruth = TCompilerIrPointerTruth(expression)
		If pointerTruth Then
			If pointerTruth.negate Then Return "(" + EmitExpression(pointerTruth.operand) + " == 0)"
			Return "(" + EmitExpression(pointerTruth.operand) + " != 0)"
		End If
		Local pointerBinary:TCompilerIrPointerBinary = TCompilerIrPointerBinary(expression)
		If pointerBinary Then Return "(" + EmitExpression(pointerBinary.left) + " " + CBinaryOperator(pointerBinary.operatorText, pointerBinary.source) + " " + EmitExpression(pointerBinary.right) + ")"
		Local structNew:TCompilerIrStructNew = TCompilerIrStructNew(expression)
		If structNew Then
			Local helperName:String
			If structNew.importedStructId.length Then
				If Not structNew.importedConstructorId.length Then Return CDefaultValue(structNew.semanticType)
				Local importedConstructor:TCompilerIrImportedStructRoutine = ImportedStructRoutineById(structNew.importedConstructorId)
				If importedConstructor Then helperName = importedConstructor.objectNewAbiName
				If Not helperName.length Then
					AddDiagnostic("BMXC2062", TBccMessages.CBackendImportedStructConstructorValueHelperMissing(structNew.importedConstructorId), structNew.source)
					Return CDefaultValue(structNew.semanticType)
				End If
			Else
				helperName = StructNewHelperName(structNew.structId, structNew.constructorFunctionId)
			End If
			Local result:String = helperName + "("
			For Local index:Int = 0 Until structNew.arguments.length
				If index Then result :+ ", "
				result :+ EmitExpression(structNew.arguments[index])
			Next
			Return result + ")"
		End If
		Local callableReference:TCompilerIrCallableReference = TCompilerIrCallableReference(expression)
		If callableReference Then
			If callableReference.abiName.length Then Return callableReference.abiName
			Return FunctionName(callableReference.functionId)
		End If
		Local closureLiteral:TCompilerIrClosureLiteral = TCompilerIrClosureLiteral(expression)
		If closureLiteral Then
			If EmbeddedObjectTypes() Then
				Local picoTargetName:String = closureLiteral.abiName
				If Not picoTargetName.length Then picoTargetName = FunctionName(closureLiteral.functionId)
				Local picoEnvironment:String = "(BMXEmbeddedObject *)&bmx_embedded_null_object"
				If closureLiteral.environment Then picoEnvironment = "(BMXEmbeddedObject *)" + EmitExpression(closureLiteral.environment)
				Return "bmx_embedded_closure_allocate((BMXEmbeddedMethod)&" + picoTargetName + ", " + picoEnvironment + ")"
			End If
			If closureLiteral.environment Then
				Local targetName:String = closureLiteral.abiName
				If Not targetName.length Then targetName = FunctionName(closureLiteral.functionId)
				Return "bmx_closure_capture_new((BBFuncPtr)&" + targetName + ", (BBOBJECT)" + EmitExpression(closureLiteral.environment) + ")"
			End If
			Return "(&" + ClosureLiteralName(closureLiteral.literalId) + ")"
		End If
		Local call:TCompilerIrCall = TCompilerIrCall(expression)
		If call Then
			If currentModule And currentModule.targetPlatform = "esp32ulp" And currentRoutine And Not call.isExternal And FunctionById(call.functionId) Then
				lpCallers :+ [currentRoutine.functionId]
				lpCallees :+ [call.functionId]
			End If
			If EmbeddedStringTypes() And call.isExternal Then
				Local picoStringExternal:TCompilerIrExternalFunction = TCompilerIrExternalFunction(externalFunctionsById.ValueForKey(call.functionId))
				If EmbeddedDesktopStringFunction(picoStringExternal) And Not EmbeddedStringRuntimeFunctionName(picoStringExternal).length Then
					AddDiagnostic("BMXC2025", TBccMessages.CBackendPicoStringMethodUnsupported(call.functionName), call.source)
					Return CDefaultValue(call.semanticType)
				End If
			End If
			Local result:String
			If call.dispatchKind = IR_CALL_DISPATCH_INTERFACE Then
				Return EmitInterfaceCall(call)
			Else If call.dispatchKind = IR_CALL_DISPATCH_INTERFACE_SUPER Then
				Local targetName:String = call.functionAbiName
				If Not targetName.length Then targetName = FunctionName(call.functionId)
				result = targetName + "(" + EmitExpression(call.receiver)
				If call.arguments.length Then result :+ ", "
				For Local index:Int = 0 Until call.arguments.length
					If index Then result :+ ", "
					result :+ EmitExpression(call.arguments[index])
				Next
				Return result + ")"
			Else If call.dispatchKind = IR_CALL_DISPATCH_IMPORTED_VIRTUAL Then
				Return EmitImportedVirtualCall(call)
			Else If call.dispatchKind = IR_CALL_DISPATCH_SUPER Then
				Return EmitSuperCall(call)
			Else If call.dispatchKind = IR_CALL_DISPATCH_STRUCT Then
				result = FunctionName(call.functionId) + "(" + EmitExpression(call.receiver)
				If call.arguments.length Then result :+ ", "
			Else If call.dispatchKind = IR_CALL_DISPATCH_TYPE_FUNCTION Then
				If EmbeddedObjectTypes() Then
					result = FunctionName(call.functionId) + "("
				Else
					Return EmitTypeFunctionCall(call)
				End If
			Else If call.dispatchKind = IR_CALL_DISPATCH_EXACT Then
				Local exactTarget:TCompilerIrFunction = FunctionById(call.functionId)
				Local exactReceiver:String = EmitExpression(call.receiver)
				exactReceiver = DebugObjectReceiver(exactReceiver, call.receiver.semanticType, call.source)
				If Not exactTarget Or Not exactTarget.receiver Then
					AddDiagnostic("BMXC2053", TBccMessages.CBackendExactMethodTargetNotEmitted(call.functionId), call.source)
					Return "0"
				End If
				result = FunctionName(call.functionId) + "((" + CType(exactTarget.receiver.semanticType, call.source) + ")" + exactReceiver
				If call.arguments.length Then result :+ ", "
			Else If call.dispatchKind = IR_CALL_DISPATCH_VIRTUAL Then
				Local receiver:String = EmitExpression(call.receiver)
				If EmbeddedObjectTypes() Then
					If call.objectSlotKind <> IR_OBJECT_SLOT_NONE Then
						Select call.objectSlotKind
							Case IR_OBJECT_SLOT_COMPARE
								Return "bmx_embedded_object_compare((void *)" + receiver + ", (void *)" + EmitExpression(call.arguments[0]) + ")"
							Case IR_OBJECT_SLOT_HASH_CODE
								Return "bmx_embedded_object_hash_code((void *)" + receiver + ")"
							Case IR_OBJECT_SLOT_EQUALS
								Return "bmx_embedded_object_equals((void *)" + receiver + ", (void *)" + EmitExpression(call.arguments[0]) + ")"
							Case IR_OBJECT_SLOT_TO_STRING
								Return "bmx_embedded_object_to_string((void *)" + receiver + ")"
							Case IR_OBJECT_SLOT_SEND_MESSAGE
								Return "bmx_embedded_object_send_message((void *)" + receiver + ", (void *)" + EmitExpression(call.arguments[0]) + ", (void *)" + EmitExpression(call.arguments[1]) + ")"
						End Select
						Return CDefaultValue(call.semanticType)
					End If
					Local dispatchClass:TCompilerIrClass = ClassById(call.classId)
					Local dispatchSlot:TCompilerIrClassFunctionSlot = ClassSlot(call.classId, call.classSlotId)
					Local dispatchIndex:Int = EmbeddedClassSlotIndex(dispatchClass, call.classSlotId)
					Local pointerType:String = EmbeddedSlotFunctionPointerType(dispatchSlot)
					If Not dispatchClass Or dispatchIndex < 0 Or Not pointerType.length Then
						AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoVirtualDispatchSlotUnavailable(), call.source)
						Return "0"
					End If
					Local checkedReceiver:String = DebugObjectReceiver(receiver, call.receiver.semanticType, call.source)
					Local receiverArgument:String = receiver
					Local receiverClass:TCompilerIrClass = ClassById(dispatchSlot.receiverClassId)
					If Not receiverClass Then receiverClass = ClassById(dispatchSlot.declaringClassId)
					If receiverClass Then receiverArgument = "(struct " + ObjectName(receiverClass.classId) + " *)" + receiver
					If dispatchSlot.receiverImportedClassId.length Then
						Local importedReceiver:TCompilerIrImportedClass = ImportedClassById(dispatchSlot.receiverImportedClassId)
						If importedReceiver Then receiverArgument = "(struct " + importedReceiver.abiName + "_obj *)" + receiver
					End If
					result = "((" + pointerType + ")((BMXEmbeddedObject *)" + checkedReceiver + ")->type->methods[" + dispatchIndex + "])(" + receiverArgument
					If call.arguments.length Then result :+ ", "
				Else
					receiver = DebugObjectReceiver(receiver, call.receiver.semanticType, call.source)
					If call.objectSlotKind <> IR_OBJECT_SLOT_NONE Then
						result = receiver + "->clas->" + ObjectSlotName(call.objectSlotKind) + "((BBOBJECT)" + receiver
						If call.arguments.length Then result :+ ", "
						For Local index:Int = 0 Until call.arguments.length
							If index Then result :+ ", "
							result :+ "(BBOBJECT)" + EmitExpression(call.arguments[index])
						Next
						Return result + ")"
					End If
					Local slot:TCompilerIrClassFunctionSlot = ClassSlot(call.classId, call.classSlotId)
					If Not slot Then
						AddDiagnostic("BMXC2053", TBccMessages.CBackendVirtualCallSlotNotEmitted(call.classId, call.classSlotId), call.source)
						Return "0"
					End If
					Local receiverArgument:String = receiver
					If slot.receiverClassId.length Then receiverArgument = "(struct " + ObjectName(slot.receiverClassId) + " *)" + receiver
					If slot.receiverImportedClassId.length Then
						Local importedReceiver:TCompilerIrImportedClass = ImportedClassById(slot.receiverImportedClassId)
						If importedReceiver Then receiverArgument = "(struct " + importedReceiver.abiName + "_obj *)" + receiver
					End If
					result = receiver + "->clas->" + ClassFunctionSlotName(slot) + "(" + receiverArgument
					If call.arguments.length Then result :+ ", "
				End If
			Else
				result = FunctionName(call.functionId) + "("
			End If
			For Local index:Int = 0 Until call.arguments.length
				If index Then result :+ ", "
				Local argument:String = EmitExpression(call.arguments[index])
				If call.isExternal Then
					Local externalFunction:TCompilerIrExternalFunction = TCompilerIrExternalFunction(externalFunctionsById.ValueForKey(call.functionId))
					If externalFunction And Not NeedsNativeStringWrapper(externalFunction) And index < externalFunction.nativeParameterTypes.length And externalFunction.nativeParameterTypes[index].length Then
						argument = "((" + externalFunction.nativeParameterTypes[index] + ")" + argument + ")"
					Else If externalFunction And index < externalFunction.parameters.length And externalFunction.isDirectMethod And index = 0 And externalFunction.parameters[index].semanticType.ToLower() = "object" Then
						' A Super Object receiver keeps concrete C storage even though
						' its IR type is Object. C requires the runtime ABI upcast.
						argument = "((" + CParameterType(externalFunction.parameters[index], call.source) + ")" + argument + ")"
					End If
				End If
				result :+ argument
			Next
			result :+ ")"
			If call.isExternal Then
				Local externalFunction:TCompilerIrExternalFunction = TCompilerIrExternalFunction(externalFunctionsById.ValueForKey(call.functionId))
				If externalFunction And Not NeedsNativeStringWrapper(externalFunction) And externalFunction.nativeReturnType.length And (IsManagedCReferenceType(call.semanticType) Or IsPointerSemanticType(call.semanticType)) Then
					' Native pointer typedefs such as HMODULE/HHOOK and specific
					' managed pointers need an explicit conversion to BlitzMax storage.
					result = "((" + CType(call.semanticType, call.source) + ")(" + result + "))"
				End If
			End If
			Return result
		End If
		Local indirect:TCompilerIrIndirectCall = TCompilerIrIndirectCall(expression)
		If indirect Then
			If currentModule And currentModule.targetPlatform = "esp32ulp" Then AddDiagnostic("BMXC2110", TBccMessages.LpCoreIndirectCallsUnsupportedBecauseTheirStackBoundUnknown(), indirect.source)
			Local result:String = "((" + EmitExpression(indirect.callee)
			result :+ ")("
			For Local index:Int = 0 Until indirect.arguments.length
				If index Then result :+ ", "
				result :+ EmitExpression(indirect.arguments[index])
			Next
			Return result + "))"
		End If
		Local closureCall:TCompilerIrClosureCall = TCompilerIrClosureCall(expression)
		If closureCall And currentModule And currentModule.targetPlatform = "esp32ulp" Then AddDiagnostic("BMXC2110", TBccMessages.LpCoreClosuresUnsupported(), closureCall.source)
		If closureCall Then Return EmitClosureCall(closureCall)
		Local callableDefault:TCompilerIrCallableDefault = TCompilerIrCallableDefault(expression)
		If callableDefault Then Return CallableSentinel(callableDefault.returnType, callableDefault.parameters, callableDefault.source, callableDefault.callingConvention)
		Local callableTruth:TCompilerIrCallableTruth = TCompilerIrCallableTruth(expression)
		If callableTruth Then
			Local operand:String = EmitExpression(callableTruth.operand)
			Local sentinel:String = CallableSentinel(callableTruth.returnType, callableTruth.parameters, callableTruth.source, callableTruth.callingConvention)
			If callableTruth.negate Then Return "((" + operand + " == 0) || (" + operand + " == " + sentinel + "))"
			Return "((" + operand + " != 0) && (" + operand + " != " + sentinel + "))"
		End If
		Local enumIntrinsic:TCompilerIrEnumIntrinsic = TCompilerIrEnumIntrinsic(expression)
		If enumIntrinsic Then Return EmitEnumIntrinsic(enumIntrinsic)
		Local unary:TCompilerIrUnary = TCompilerIrUnary(expression)
		If unary Then
			If unary.operatorText.ToLower() = "stackalloc" Then Return "bbStackAlloc(" + EmitExpression(unary.operand) + ")"
			If unary.measureType.length Then
				If unary.operatorText.ToLower() = "sizeof" Then Return "(sizeof(" + CType(unary.measureType, unary.source) + "))"
				If unary.operatorText.ToLower() = "alignof" Then Return "(__alignof__(" + CType(unary.measureType, unary.source) + "))"
			End If
			Return "(" + CUnaryOperator(unary.operatorText, unary.source) + EmitExpression(unary.operand) + ")"
		End If
		Local binary:TCompilerIrBinary = TCompilerIrBinary(expression)
		If binary Then
			If binary.operatorText = "discard-left" Then Return "((void)(" + EmitExpression(binary.left) + "), " + EmitExpression(binary.right) + ")"
			If binary.operatorText = "struct-compare" Or binary.operatorText = "=" Or binary.operatorText = "<>" Then
				Local structTag:String = ComparisonStructTag(binary.left.semanticType)
				If structTag.length Then
					Return TCompilerStructComparison.HelperName(structTag, binary.operatorText = "struct-compare", binary.operatorText = "<>") + "(" + EmitExpression(binary.left) + ", " + EmitExpression(binary.right) + ")"
				End If
			End If
			If binary.operatorText = "^" Then
				If currentModule And currentModule.targetPlatform = "esp32ulp" Then
					Return "((" + CType(binary.semanticType, binary.source) + ")pow((double)(" + EmitExpression(binary.left) + "), (double)(" + EmitExpression(binary.right) + ")))"
				End If
				Return "((" + CType(binary.semanticType, binary.source) + ")bbFloatPow((BBDOUBLE)(" + EmitExpression(binary.left) + "), (BBDOUBLE)(" + EmitExpression(binary.right) + ")))"
			End If
			If binary.operatorText.ToLower() = "mod" Then
				Select binary.semanticType.ToLower()
					Case "float", "double", "float64"
						If currentModule And currentModule.targetPlatform = "esp32ulp" Then
							Return "((" + CType(binary.semanticType, binary.source) + ")fmod((double)(" + EmitExpression(binary.left) + "), (double)(" + EmitExpression(binary.right) + ")))"
						End If
						Return "((" + CType(binary.semanticType, binary.source) + ")bbFloatMod((BBDOUBLE)(" + EmitExpression(binary.left) + "), (BBDOUBLE)(" + EmitExpression(binary.right) + ")))"
				End Select
			End If
			Return "(" + EmitExpression(binary.left) + " " + CBinaryOperator(binary.operatorText, binary.source) + " " + EmitExpression(binary.right) + ")"
		End If
		Local conversion:TCompilerIrConversion = TCompilerIrConversion(expression)
		If conversion Then Return EmitConversion(conversion)
		Local concat:TCompilerIrStringConcat = TCompilerIrStringConcat(expression)
		If concat Then
			If EmbeddedStringTypes() Then
				Return "bmx_embedded_string_concat(" + EmitExpression(concat.left) + ", " + EmitExpression(concat.right) + ")"
			End If
			Return "bbStringConcat(" + EmitExpression(concat.left) + ", " + EmitExpression(concat.right) + ")"
		End If
		Local comparison:TCompilerIrStringCompare = TCompilerIrStringCompare(expression)
		If comparison Then
			Local comparisonCall:String
			If EmbeddedStringTypes() Then
				If comparison.operatorText = "=" Or comparison.operatorText = "<>" Then
					comparisonCall = "bmx_embedded_string_equals(" + EmitExpression(comparison.left) + ", " + EmitExpression(comparison.right) + ")"
					If comparison.operatorText = "=" Then Return "(" + comparisonCall + " != 0)"
					Return "(" + comparisonCall + " == 0)"
				End If
				comparisonCall = "bmx_embedded_string_compare(" + EmitExpression(comparison.left) + ", " + EmitExpression(comparison.right) + ")"
				Return "(" + comparisonCall + " " + CBinaryOperator(comparison.operatorText, comparison.source) + " 0)"
			End If
			If comparison.operatorText = "=" Or comparison.operatorText = "<>" Then
				comparisonCall = "bbStringEquals(" + EmitExpression(comparison.left) + ", " + EmitExpression(comparison.right) + ")"
				If comparison.operatorText = "=" Then Return "(" + comparisonCall + " == 1)"
				Return "(" + comparisonCall + " != 1)"
			End If
			comparisonCall = "bbStringCompare(" + EmitExpression(comparison.left) + ", " + EmitExpression(comparison.right) + ")"
			Return "(" + comparisonCall + " " + CBinaryOperator(comparison.operatorText, comparison.source) + " 0)"
		End If
		Local truth:TCompilerIrManagedTruth = TCompilerIrManagedTruth(expression)
		If truth Then
			If truth.managedKind = IR_MANAGED_REFERENCE_STRING Or truth.managedKind = IR_MANAGED_REFERENCE_ARRAY Or truth.managedKind = IR_MANAGED_REFERENCE_OBJECT Or truth.managedKind = IR_MANAGED_REFERENCE_CLOSURE Then
				Local truthOperator:String = "!="
				If truth.negate Then truthOperator = "=="
				Local sentinel:String = "&bbEmptyString"
				If truth.managedKind = IR_MANAGED_REFERENCE_STRING And EmbeddedStringTypes() Then sentinel = "&bmx_embedded_empty_string"
				If truth.managedKind = IR_MANAGED_REFERENCE_ARRAY Then
					If EmbeddedArrayTypes() Then sentinel = "&bmx_embedded_empty_array" Else sentinel = "&bbEmptyArray"
				End If
				If truth.managedKind = IR_MANAGED_REFERENCE_OBJECT Then
					If EmbeddedObjectTypes() Then sentinel = "((" + CType(truth.operand.semanticType, truth.source) + ")&bmx_embedded_null_object)" Else sentinel = "((" + CType(truth.operand.semanticType, truth.source) + ")&bbNullObject)"
				End If
				If truth.managedKind = IR_MANAGED_REFERENCE_CLOSURE Then
					If EmbeddedObjectTypes() Then sentinel = "((BMXEmbeddedClosure *)&bmx_embedded_null_object)" Else sentinel = "((BBClosure *)&bbNullObject)"
				End If
				Local truthOperand:String = DebugManagedValue(EmitExpression(truth.operand), truth.managedKind, truth.operand.semanticType, truth.source)
				Return "(" + truthOperand + " " + truthOperator + " " + sentinel + ")"
			End If
			AddDiagnostic("BMXC2014", TBccMessages.CBackendManagedTruthSentinelMappingMissing(truth.managedKind), truth.source)
			Return "0"
		End If
		Local defaultValue:TCompilerIrManagedDefault = TCompilerIrManagedDefault(expression)
		If defaultValue Then
			Select defaultValue.managedKind
				Case IR_MANAGED_REFERENCE_STRING
					If EmbeddedStringTypes() Then Return "&bmx_embedded_empty_string"
					Return "&bbEmptyString"
				Case IR_MANAGED_REFERENCE_ARRAY
					If EmbeddedArrayTypes() Then Return "&bmx_embedded_empty_array"
					Return "&bbEmptyArray"
				Case IR_MANAGED_REFERENCE_OBJECT
					If EmbeddedObjectTypes() Then Return "((" + CType(defaultValue.semanticType, defaultValue.source) + ")&bmx_embedded_null_object)"
					Return "((" + CType(defaultValue.semanticType, defaultValue.source) + ")&bbNullObject)"
				Case IR_MANAGED_REFERENCE_CLOSURE
					If EmbeddedObjectTypes() Then Return "((BMXEmbeddedClosure *)&bmx_embedded_null_object)"
					Return "((BBClosure *)&bbNullObject)"
			End Select
			AddDiagnostic("BMXC2014", TBccMessages.CBackendManagedDefaultSentinelMappingMissing(defaultValue.managedKind), defaultValue.source)
			Return "0"
		End If
		Local identity:TCompilerIrManagedIdentity = TCompilerIrManagedIdentity(expression)
		If identity Then
			Local identityOperator:String = "=="
			If identity.operatorText = "<>" Then identityOperator = "!="
			Local leftIdentity:String = DebugManagedValue(EmitExpression(identity.left), identity.managedKind, identity.left.semanticType, identity.source)
			Local rightIdentity:String = DebugManagedValue(EmitExpression(identity.right), identity.managedKind, identity.right.semanticType, identity.source)
			If identity.managedKind = IR_MANAGED_REFERENCE_OBJECT And EmbeddedObjectTypes() Then
				leftIdentity = "(void *)" + leftIdentity
				rightIdentity = "(void *)" + rightIdentity
			Else If identity.managedKind = IR_MANAGED_REFERENCE_OBJECT Or identity.managedKind = IR_MANAGED_REFERENCE_CLOSURE Then
				leftIdentity = "(BBOBJECT)" + leftIdentity
				rightIdentity = "(BBOBJECT)" + rightIdentity
			End If
			Return "(" + leftIdentity + " " + identityOperator + " " + rightIdentity + ")"
		End If
		Local arrayNew:TCompilerIrArrayNew = TCompilerIrArrayNew(expression)
		If arrayNew Then
			If EmbeddedArrayTypes() Then
				If arrayNew.rank <> 1 Or arrayNew.dimensions.length <> 1 Then
					AddDiagnostic("BMXC2028", TBccMessages.CBackendPicoArrayRequiresOneDimension(), arrayNew.source)
					Return "&bmx_embedded_empty_array"
				End If
				If Not EmbeddedArrayElementSupported(arrayNew.elementType) Then
					AddDiagnostic("BMXC2028", TBccMessages.CBackendPicoArrayElementTypeUnsupported(arrayNew.elementType), arrayNew.source)
					Return "&bmx_embedded_empty_array"
				End If
				If IsLiteralZeroLengthArray(arrayNew) Then Return "&bmx_embedded_empty_array"
				Local initializer:String = "0"
				If arrayNew.structId.length Then
					Local elementStruct:TCompilerIrStruct = StructById(arrayNew.structId)
					If Not EmbeddedPlainStructSupported(elementStruct) Then
						AddDiagnostic("BMXC2091", TBccMessages.CBackendPicoArrayElementStructUnsupported(arrayNew.elementType), arrayNew.source)
						Return "&bmx_embedded_empty_array"
					End If
					initializer = StructArrayInitializerName(arrayNew.structId, "")
				Else If arrayNew.importedStructId.length Then
					Local importedElementStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(arrayNew.importedStructId))
					If Not EmbeddedPlainImportedStructSupported(importedElementStruct) Or Not importedElementStruct.elementInitializerAbiName.length Then
						AddDiagnostic("BMXC2091", TBccMessages.CBackendPicoImportedArrayElementInitializerMissing(arrayNew.elementType), arrayNew.source)
						Return "&bmx_embedded_empty_array"
					End If
					initializer = importedElementStruct.elementInitializerAbiName
				End If
				Local valueDescriptor:String = "0"
				If arrayNew.structId.length Then
					Local descriptorStruct:TCompilerIrStruct = StructById(arrayNew.structId)
					If descriptorStruct And descriptorStruct.containsManagedReferences Then valueDescriptor = "&" + EmbeddedStructDescriptorName(descriptorStruct)
				Else If arrayNew.importedStructId.length Then
					Local importedDescriptorStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(arrayNew.importedStructId))
					If importedDescriptorStruct And importedDescriptorStruct.containsManagedReferences Then valueDescriptor = "&" + EmbeddedImportedStructDescriptorName(importedDescriptorStruct)
				End If
				Return "bmx_embedded_array_new_1d((int32_t)(" + EmitExpression(arrayNew.dimensions[0]) + "), (uint32_t)sizeof(" + CType(arrayNew.elementType, arrayNew.source) + "), " + EmbeddedArrayElementKind(arrayNew.elementType) + ", " + initializer + ", " + valueDescriptor + ")"
			End If
			If IsLiteralZeroLengthArray(arrayNew) Then Return "&bbEmptyArray"
			If arrayNew.rank = 1 And arrayNew.dimensions.length = 1 Then
				If arrayNew.enumId.length Then
					Local arrayEnum:TCompilerIrEnum = EnumById(arrayNew.enumId)
					If Not arrayEnum Or Not arrayEnum.runtimeDescriptor Then
						AddDiagnostic("BMXC2076", TBccMessages.CBackendEnumArrayElementDescriptorMissing(arrayNew.elementType), arrayNew.source)
						Return "&bbEmptyArray"
					End If
					Return "bbArrayNew1DEnum(" + CQuoted(arrayNew.elementEncoding) + ", " + EmitExpression(arrayNew.dimensions[0]) + ", " + arrayEnum.runtimeDescriptor.descriptorAbiName + ")"
				End If
				If arrayNew.structId.length Or arrayNew.importedStructId.length Then
					If arrayNew.importedStructId.length Then
						Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(arrayNew.importedStructId))
						If Not importedStruct Then
							AddDiagnostic("BMXC2071", TBccMessages.CBackendImportedStructArrayElementLayoutMissing(arrayNew.elementType), arrayNew.source)
							Return "&bbEmptyArray"
						End If
						Return PublishedStructArrayNewName(importedStruct.abiName) + "(" + EmitExpression(arrayNew.dimensions[0]) + ")"
					End If
					Local initializerName:String = StructArrayInitializerName(arrayNew.structId, arrayNew.importedStructId)
					Return "bbArrayNew1DStruct(" + CQuoted(arrayNew.elementEncoding) + ", " + EmitExpression(arrayNew.dimensions[0]) + ", sizeof(" + CType(arrayNew.elementType, arrayNew.source) + "), " + initializerName + ")"
				End If
				Return "bbArrayNew1D(" + CQuoted(arrayNew.elementEncoding) + ", " + EmitExpression(arrayNew.dimensions[0]) + ")"
			End If
			If arrayNew.rank > 1 And arrayNew.dimensions.length = arrayNew.rank Then
				Local dimensions:String
				For Local dimension:TCompilerIrExpression = EachIn arrayNew.dimensions
					dimensions :+ ", " + EmitExpression(dimension)
				Next
				If arrayNew.enumId.length Then
					Local arrayEnum:TCompilerIrEnum = EnumById(arrayNew.enumId)
					If Not arrayEnum Or Not arrayEnum.runtimeDescriptor Then
						AddDiagnostic("BMXC2076", TBccMessages.CBackendEnumArrayElementDescriptorMissing(arrayNew.elementType), arrayNew.source)
						Return "&bbEmptyArray"
					End If
					Return "bbArrayNewEnum(" + CQuoted(arrayNew.elementEncoding) + ", " + arrayEnum.runtimeDescriptor.descriptorAbiName + ", " + arrayNew.rank + dimensions + ")"
				End If
				If arrayNew.structId.length Then
					Return "bbArrayNewStruct(" + CQuoted(arrayNew.elementEncoding) + ", sizeof(" + CType(arrayNew.elementType, arrayNew.source) + "), " + StructArrayInitializerName(arrayNew.structId, "") + ", " + arrayNew.rank + dimensions + ")"
				End If
				If arrayNew.importedStructId.length Then
					Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(arrayNew.importedStructId))
					If Not importedStruct Or Not importedStruct.elementInitializerAbiName.length Then
						AddDiagnostic("BMXC2050", TBccMessages.CBackendMultidimensionalImportedStructArrayInitializerMissing(), arrayNew.source)
						Return "&bbEmptyArray"
					End If
					Return "bbArrayNewStruct(" + CQuoted(arrayNew.elementEncoding) + ", sizeof(" + CType(arrayNew.elementType, arrayNew.source) + "), " + importedStruct.elementInitializerAbiName + ", " + arrayNew.rank + dimensions + ")"
				End If
				Return "bbArrayNew(" + CQuoted(arrayNew.elementEncoding) + ", " + arrayNew.rank + dimensions + ")"
			End If
			AddDiagnostic("BMXC2050", TBccMessages.CBackendArrayAllocationRankMismatch(), arrayNew.source)
			Return "&bbEmptyArray"
		End If
		Local arrayLength:TCompilerIrArrayLength = TCompilerIrArrayLength(expression)
		If arrayLength Then
			If EmbeddedArrayTypes() Then Return "((" + EmitExpression(arrayLength.receiver) + ")->length)"
			Return "((" + DebugManagedValue(EmitExpression(arrayLength.receiver), IR_MANAGED_REFERENCE_ARRAY, arrayLength.receiver.semanticType, arrayLength.source) + ")->scales[0])"
		End If
		Local stringSlice:TCompilerIrStringSlice = TCompilerIrStringSlice(expression)
		If stringSlice Then
			Local receiver:String = DebugManagedValue(EmitExpression(stringSlice.receiver), IR_MANAGED_REFERENCE_STRING, stringSlice.receiver.semanticType, stringSlice.source)
			Local lowerBound:String = EmitExpression(stringSlice.lowerBound)
			If stringSlice.lowerFromEnd Then lowerBound = "((" + receiver + ")->length - (" + lowerBound + "))"
			Local upperBound:String
			If stringSlice.upperBoundOmitted Then
				upperBound = "((" + receiver + ")->length)"
			Else
				upperBound = EmitExpression(stringSlice.upperBound)
				If stringSlice.upperFromEnd Then upperBound = "((" + receiver + ")->length - (" + upperBound + "))"
			End If
			If EmbeddedStringTypes() Then Return "bmx_embedded_string_slice(" + receiver + ", " + lowerBound + ", " + upperBound + ")"
			Return "bbStringSlice(" + receiver + ", " + lowerBound + ", " + upperBound + ")"
		End If
		Local stringLength:TCompilerIrStringLength = TCompilerIrStringLength(expression)
		If stringLength Then Return "((" + DebugManagedValue(EmitExpression(stringLength.receiver), IR_MANAGED_REFERENCE_STRING, stringLength.receiver.semanticType, stringLength.source) + ")->length)"
		Local stringElement:TCompilerIrStringElement = TCompilerIrStringElement(expression)
		If stringElement Then
			If runtimeTypes And stringElement.boundsCheck Then Return "bmx_debug_string_element(" + DebugManagedValue(EmitExpression(stringElement.receiver), IR_MANAGED_REFERENCE_STRING, stringElement.receiver.semanticType, stringElement.source) + ", " + EmitExpression(stringElement.index) + ")"
			Local indexType:String = "BBUINT"
			If EmbeddedStringTypes() Then indexType = "uint32_t"
			Return "((" + EmitExpression(stringElement.receiver) + ")->buf[(" + indexType + ")" + EmitExpression(stringElement.index) + "])"
		End If
		Local stringAsc:TCompilerIrStringAsc = TCompilerIrStringAsc(expression)
		If stringAsc Then
			If EmbeddedStringTypes() Then Return "bmx_embedded_string_asc(" + EmitExpression(stringAsc.receiver) + ")"
			Return "bbStringAsc(" + EmitExpression(stringAsc.receiver) + ")"
		End If
		Local stringChr:TCompilerIrStringChr = TCompilerIrStringChr(expression)
		If stringChr Then
			If EmbeddedStringTypes() Then Return "bmx_embedded_string_from_char(" + EmitExpression(stringChr.codePoint) + ")"
			Return "bbStringFromChar(" + EmitExpression(stringChr.codePoint) + ")"
		End If
		Local arraySlice:TCompilerIrArraySlice = TCompilerIrArraySlice(expression)
		If arraySlice Then
			If EmbeddedArrayTypes() Then
				If Not EmbeddedArrayElementSupported(arraySlice.elementType) Then
					AddDiagnostic("BMXC2028", TBccMessages.CBackendPicoArrayElementTypeUnsupported(arraySlice.elementType), arraySlice.source)
					Return "&bmx_embedded_empty_array"
				End If
				Local receiver:String = EmitExpression(arraySlice.receiver)
				Local lowerBound:String = EmitExpression(arraySlice.lowerBound)
				If arraySlice.lowerFromEnd Then lowerBound = "((" + receiver + ")->length - (" + lowerBound + "))"
				Local upperBound:String
				If arraySlice.upperBoundOmitted Then
					upperBound = "((" + receiver + ")->length)"
				Else
					upperBound = EmitExpression(arraySlice.upperBound)
					If arraySlice.upperFromEnd Then upperBound = "((" + receiver + ")->length - (" + upperBound + "))"
				End If
				Local initializer:String = "0"
				If arraySlice.structId.length Then
					initializer = StructArrayInitializerName(arraySlice.structId, "")
				Else If arraySlice.importedStructId.length Then
					Local importedElementStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(arraySlice.importedStructId))
					If Not importedElementStruct Or Not importedElementStruct.elementInitializerAbiName.length Then
						AddDiagnostic("BMXC2091", TBccMessages.CBackendPicoImportedArrayElementInitializerMissing(arraySlice.elementType), arraySlice.source)
						Return "&bmx_embedded_empty_array"
					End If
					initializer = importedElementStruct.elementInitializerAbiName
				End If
				Local valueDescriptor:String = "0"
				If arraySlice.structId.length Then
					Local descriptorStruct:TCompilerIrStruct = StructById(arraySlice.structId)
					If descriptorStruct And descriptorStruct.containsManagedReferences Then valueDescriptor = "&" + EmbeddedStructDescriptorName(descriptorStruct)
				Else If arraySlice.importedStructId.length Then
					Local importedDescriptorStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(arraySlice.importedStructId))
					If importedDescriptorStruct And importedDescriptorStruct.containsManagedReferences Then valueDescriptor = "&" + EmbeddedImportedStructDescriptorName(importedDescriptorStruct)
				End If
				Return "bmx_embedded_array_slice(" + receiver + ", " + lowerBound + ", " + upperBound + ", (uint32_t)sizeof(" + CType(arraySlice.elementType, arraySlice.source) + "), " + EmbeddedArrayElementKind(arraySlice.elementType) + ", " + initializer + ", " + valueDescriptor + ")"
			End If
			Local receiver:String = DebugManagedValue(EmitExpression(arraySlice.receiver), IR_MANAGED_REFERENCE_ARRAY, arraySlice.receiver.semanticType, arraySlice.source)
			Local lowerBound:String = EmitExpression(arraySlice.lowerBound)
			If arraySlice.lowerFromEnd Then lowerBound = "((" + receiver + ")->scales[0] - (" + lowerBound + "))"
			Local upperBound:String
			If arraySlice.upperBoundOmitted Then
				upperBound = "((" + receiver + ")->scales[0])"
			Else
				upperBound = EmitExpression(arraySlice.upperBound)
				If arraySlice.upperFromEnd Then upperBound = "((" + receiver + ")->scales[0] - (" + upperBound + "))"
			End If
			If arraySlice.structId.length Then
				Return "bbArraySliceStruct(" + CQuoted(arraySlice.elementEncoding) + ", " + receiver + ", " + lowerBound + ", " + upperBound + ", sizeof(struct " + StructName(arraySlice.structId) + "), " + StructArrayInitializerName(arraySlice.structId, "") + ")"
			End If
			If arraySlice.importedStructId.length Then
				Local sliceImportedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(arraySlice.importedStructId))
				If sliceImportedStruct Then Return PublishedStructArraySliceName(sliceImportedStruct.abiName) + "(" + receiver + ", " + lowerBound + ", " + upperBound + ")"
			End If
			Return "bbArraySlice(" + CQuoted(arraySlice.elementEncoding) + ", " + receiver + ", " + lowerBound + ", " + upperBound + ")"
		End If
		Local arrayElement:TCompilerIrArrayElement = TCompilerIrArrayElement(expression)
		If arrayElement Then
			If EmbeddedArrayTypes() And Not arrayElement.isStaticArray Then
				If arrayElement.rank <> 1 Or arrayElement.indexes.length <> 1 Then
					AddDiagnostic("BMXC2028", TBccMessages.CBackendPicoArrayIndexRequiresOneDimension(), arrayElement.source)
					Return "0"
				End If
				If Not EmbeddedArrayElementSupported(arrayElement.elementType) Or arrayElement.callableReturnType.length Then
					AddDiagnostic("BMXC2028", TBccMessages.CBackendPicoArrayElementTypeUnsupported(arrayElement.elementType), arrayElement.source)
					Return "0"
				End If
				If arrayElement.structId.length And Not EmbeddedPlainStructSupported(StructById(arrayElement.structId)) Then
					AddDiagnostic("BMXC2091", TBccMessages.CBackendPicoArrayElementStructUnsupported(arrayElement.elementType), arrayElement.source)
					Return "0"
				End If
				If arrayElement.importedStructId.length And Not EmbeddedPlainImportedStructSupported(TCompilerIrImportedStruct(importedStructsById.ValueForKey(arrayElement.importedStructId))) Then
					AddDiagnostic("BMXC2091", TBccMessages.CBackendPicoImportedArrayElementStructUnsupported(arrayElement.elementType), arrayElement.source)
					Return "0"
				End If
				Local picoElementType:String = CType(arrayElement.elementType, arrayElement.source)
				Return "(*((" + picoElementType + " *)bmx_embedded_array_element(" + EmitExpression(arrayElement.receiver) + ", (int32_t)(" + EmitExpression(arrayElement.indexes[0]) + "), (uint32_t)sizeof(" + picoElementType + "))))"
			End If
			Local arrayElementType:String
			Local arrayElementPointerType:String
			Local arrayElementDataPointerType:String
			If arrayElement.callableReturnType.length Then
				arrayElementType = CCallablePointerType(arrayElement.callableReturnType, arrayElement.callableParameters, 1, arrayElement.source, arrayElement.callableCallingConvention)
				arrayElementPointerType = CCallablePointerType(arrayElement.callableReturnType, arrayElement.callableParameters, 2, arrayElement.source, arrayElement.callableCallingConvention)
				arrayElementDataPointerType = arrayElementPointerType
			Else
				arrayElementType = CType(arrayElement.elementType, arrayElement.source)
				arrayElementPointerType = arrayElementType + " *"
				arrayElementDataPointerType = arrayElementType + "*"
			End If
			If arrayElement.isStaticArray And arrayElement.indexes.length = 1 Then
				If runtimeTypes And arrayElement.boundsCheckKind = IR_BOUNDS_CHECK_STATIC_ARRAY Then
					Return "(*((" + arrayElementPointerType + ")bmx_debug_static_array_element((void *)" + EmitExpression(arrayElement.receiver) + ", (BBINT)" + EmitExpression(arrayElement.indexes[0]) + ", (BBUINT)" + arrayElement.boundsLength + ", sizeof(" + arrayElementType + "))))"
				End If
				Return EmitExpression(arrayElement.receiver) + "[" + EmitExpression(arrayElement.indexes[0]) + "]"
			End If
			If arrayElement.rank = 1 And arrayElement.indexes.length = 1 Then
				If runtimeTypes And arrayElement.boundsCheckKind = IR_BOUNDS_CHECK_DYNAMIC_ARRAY Then
					Return "(*((" + arrayElementPointerType + ")bmx_debug_array_element((BBARRAY)" + EmitExpression(arrayElement.receiver) + ", (BBINT)" + EmitExpression(arrayElement.indexes[0]) + ", sizeof(" + arrayElementType + "))))"
				End If
				Return "((" + arrayElementDataPointerType + ")BBARRAYDATA(" + EmitExpression(arrayElement.receiver) + ", 1))[" + EmitExpression(arrayElement.indexes[0]) + "]"
			End If
			If arrayElement.rank > 1 And arrayElement.indexes.length = arrayElement.rank Then
				Local receiver:String = EmitExpression(arrayElement.receiver)
				Local linearIndex:String
				For Local index:Int = 0 Until arrayElement.indexes.length
					If linearIndex.length Then linearIndex :+ " + "
					Local indexValue:String = EmitExpression(arrayElement.indexes[index])
					If index < arrayElement.indexes.length - 1 Then linearIndex :+ "((" + indexValue + ") * " + receiver + "->scales[" + (index + 1) + "])" Else linearIndex :+ "(" + indexValue + ")"
				Next
				If runtimeTypes And arrayElement.boundsCheckKind = IR_BOUNDS_CHECK_DYNAMIC_ARRAY Then
					Return "(*((" + arrayElementPointerType + ")bmx_debug_array_element(" + receiver + ", (BBINT)(" + linearIndex + "), sizeof(" + arrayElementType + "))))"
				End If
				Local dataExpression:String = "BBARRAYDATA(" + receiver + ", 1)"
				Return "((" + arrayElementDataPointerType + ")" + dataExpression + ")[" + linearIndex + "]"
			End If
			AddDiagnostic("BMXC2051", TBccMessages.CBackendArrayElementRankMismatch(), arrayElement.source)
			Return "0"
		End If
		Local pointerElement:TCompilerIrPointerElement = TCompilerIrPointerElement(expression)
		If pointerElement Then
			Local elementType:String = CType(pointerElement.elementType, pointerElement.source)
			If runtimeTypes And pointerElement.nullCheck Then
				Return "(*((" + elementType + " *)bmx_debug_pointer_element((void *)" + EmitExpression(pointerElement.receiver) + ", (ptrdiff_t)" + EmitExpression(pointerElement.index) + ", sizeof(" + elementType + "))))"
			End If
			Return "(((" + elementType + " *)" + EmitExpression(pointerElement.receiver) + ")[" + EmitExpression(pointerElement.index) + "])"
		End If
		Local arrayConcat:TCompilerIrArrayConcat = TCompilerIrArrayConcat(expression)
		If arrayConcat Then
			If EmbeddedArrayTypes() Then
				Return "bmx_embedded_array_concat(" + EmitExpression(arrayConcat.left) + ", " + EmitExpression(arrayConcat.right) + ")"
			End If
			Return "bbArrayConcat(" + CQuoted(arrayConcat.elementEncoding) + ", " + EmitExpression(arrayConcat.left) + ", " + EmitExpression(arrayConcat.right) + ")"
		End If
		Local arrayLiteral:TCompilerIrArrayLiteral = TCompilerIrArrayLiteral(expression)
		If arrayLiteral Then
			If EmbeddedArrayTypes() Then
				If Not arrayLiteral.elements.length Then Return "&bmx_embedded_empty_array"
				If Not EmbeddedArrayElementSupported(arrayLiteral.elementType) Or arrayLiteral.callableReturnType.length Then
					AddDiagnostic("BMXC2028", TBccMessages.CBackendPicoArrayLiteralElementTypeUnsupported(arrayLiteral.elementType), arrayLiteral.source)
					Return "&bmx_embedded_empty_array"
				End If
				Local initializer:String = "0"
				If arrayLiteral.structId.length Then
					Local elementStruct:TCompilerIrStruct = StructById(arrayLiteral.structId)
					If Not EmbeddedPlainStructSupported(elementStruct) Then
						AddDiagnostic("BMXC2091", TBccMessages.CBackendPicoArrayLiteralElementStructUnsupported(arrayLiteral.elementType), arrayLiteral.source)
						Return "&bmx_embedded_empty_array"
					End If
					initializer = StructArrayInitializerName(arrayLiteral.structId, "")
				Else If arrayLiteral.importedStructId.length Then
					Local importedElementStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(arrayLiteral.importedStructId))
					If Not EmbeddedPlainImportedStructSupported(importedElementStruct) Or Not importedElementStruct.elementInitializerAbiName.length Then
						AddDiagnostic("BMXC2091", TBccMessages.CBackendPicoImportedArrayLiteralElementInitializerMissing(arrayLiteral.elementType), arrayLiteral.source)
						Return "&bmx_embedded_empty_array"
					End If
					initializer = importedElementStruct.elementInitializerAbiName
				End If
				Local valueDescriptor:String = "0"
				If arrayLiteral.structId.length Then
					Local descriptorStruct:TCompilerIrStruct = StructById(arrayLiteral.structId)
					If descriptorStruct And descriptorStruct.containsManagedReferences Then valueDescriptor = "&" + EmbeddedStructDescriptorName(descriptorStruct)
				Else If arrayLiteral.importedStructId.length Then
					Local importedDescriptorStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(arrayLiteral.importedStructId))
					If importedDescriptorStruct And importedDescriptorStruct.containsManagedReferences Then valueDescriptor = "&" + EmbeddedImportedStructDescriptorName(importedDescriptorStruct)
				End If
				Local elementDataType:String = CType(arrayLiteral.elementType, arrayLiteral.source) + "[]"
				Local picoResult:TStringBuilder = New TStringBuilder(256)
				picoResult.Append("bmx_embedded_array_from_data(" + arrayLiteral.elements.length + ", (uint32_t)sizeof(" + CType(arrayLiteral.elementType, arrayLiteral.source) + "), " + EmbeddedArrayElementKind(arrayLiteral.elementType) + ", " + initializer + ", " + valueDescriptor + ", (" + elementDataType + "){")
				For Local picoIndex:Int = 0 Until arrayLiteral.elements.length
					If picoIndex Then picoResult.Append(", ")
					picoResult.Append(EmitExpression(arrayLiteral.elements[picoIndex]))
				Next
				picoResult.Append("})")
				Return picoResult.ToString()
			End If
			If Not arrayLiteral.elements.length Then Return "&bbEmptyArray"
			Local arrayFromDataName:String = "bbArrayFromData"
			If arrayLiteral.enumId.length Then arrayFromDataName = "bbArrayFromDataSize"
			If arrayLiteral.structId.length Or arrayLiteral.importedStructId.length Then arrayFromDataName = "bbArrayFromDataStruct"
			Local elementDataType:String
			If arrayLiteral.callableReturnType.length Then
				elementDataType = CCallableFieldDeclaration(arrayLiteral.callableReturnType, arrayLiteral.callableParameters, "[]", arrayLiteral.source, arrayLiteral.callableCallingConvention)
			Else
				elementDataType = CType(arrayLiteral.elementType, arrayLiteral.source) + "[]"
			End If
			Local result:TStringBuilder = New TStringBuilder(256)
			result.Append(arrayFromDataName + "(" + CQuoted(arrayLiteral.elementEncoding) + ", " + arrayLiteral.elements.length + ", (" + elementDataType + "){")
			For Local index:Int = 0 Until arrayLiteral.elements.length
				If index Then result.Append(", ")
				result.Append(EmitExpression(arrayLiteral.elements[index]))
			Next
			result.Append("}")
			If arrayLiteral.enumId.length Or arrayLiteral.structId.length Or arrayLiteral.importedStructId.length Then result.Append(", sizeof(" + CType(arrayLiteral.elementType, arrayLiteral.source) + ")")
			result.Append(")")
			Return result.ToString()
		End If
		Local objectNew:TCompilerIrObjectNew = TCompilerIrObjectNew(expression)
		If objectNew Then
			If objectNew.importedClassId.length Then Return EmitImportedObjectNew(objectNew)
			Local irClass:TCompilerIrClass = ClassById(objectNew.classId)
			If irClass Then
				If EmbeddedObjectTypes() Then
					If objectNew.dynamicClassSource Then
						AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoDynamicObjectAllocationUnsupported(), objectNew.source)
						Return "((struct " + ObjectName(irClass.classId) + " *)&bmx_embedded_null_object)"
					End If
					If objectNew.constructorFunctionId.length Then
						Local picoNewResult:String = ObjectNewHelperName(objectNew.constructorFunctionId) + "("
						For Local index:Int = 0 Until objectNew.arguments.length
							If index Then picoNewResult :+ ", "
							picoNewResult :+ EmitExpression(objectNew.arguments[index])
						Next
						Return picoNewResult + ")"
					End If
					Return EmbeddedDefaultObjectNewName(irClass) + "()"
				End If
				Local classExpression:String = "(BBClass *)&" + DescriptorName(irClass.classId)
				If objectNew.dynamicClassSource Then classExpression = "((BBOBJECT)" + EmitExpression(objectNew.dynamicClassSource) + ")->clas"
				If objectNew.constructorFunctionId.length Then
					Local result:String = ObjectNewHelperName(objectNew.constructorFunctionId) + "(" + classExpression
					For Local argument:TCompilerIrExpression = EachIn objectNew.arguments
						result :+ ", " + EmitExpression(argument)
					Next
					Return result + ")"
				End If
				Local allocator:String = "bbObjectAtomicNew"
				If irClass.hasManagedFields Or objectNew.dynamicClassSource Then allocator = "bbObjectNew"
				Return "((struct " + ObjectName(irClass.classId) + " *)" + allocator + "(" + classExpression + "))"
			End If
			If objectNew.dynamicClassSource Then Return "((" + CType(objectNew.semanticType, objectNew.source) + ")bbObjectNew(((BBOBJECT)" + EmitExpression(objectNew.dynamicClassSource) + ")->clas))"
			AddDiagnostic("BMXC2052", TBccMessages.CBackendObjectAllocationClassLayoutMissing(objectNew.classId), objectNew.source)
			Return "&bbNullObject"
		End If
		Local fieldAccess:TCompilerIrFieldAccess = TCompilerIrFieldAccess(expression)
		If fieldAccess Then
			If fieldAccess.importedFieldId.length Then
				Local importedField:TCompilerIrImportedField = TCompilerIrImportedField(importedFieldsById.ValueForKey(fieldAccess.importedFieldId))
				If importedField Then
					If fieldAccess.importedStructId.length Then
						Local importedOperator:String = "."
						If fieldAccess.receiverIsPointer Then importedOperator = "->"
						Return "(" + EmitExpression(fieldAccess.receiver) + importedOperator + importedField.abiName + ")"
					End If
					Local importedReceiver:String = EmitExpression(fieldAccess.receiver)
					importedReceiver = DebugObjectReceiver(importedReceiver, fieldAccess.receiver.semanticType, fieldAccess.source)
					Return "(" + importedReceiver + "->" + importedField.abiName + ")"
				End If
				AddDiagnostic("BMXC2059", TBccMessages.CBackendImportedFieldAbiRecordMissing(fieldAccess.importedFieldId), fieldAccess.source)
				Return "0"
			End If
			If fieldAccess.structId.length Then
				Local structOperator:String = "."
				If fieldAccess.receiverIsPointer Then structOperator = "->"
				Return "(" + EmitExpression(fieldAccess.receiver) + structOperator + StructFieldName(fieldAccess.structId, fieldAccess.fieldId) + ")"
			End If
			Local receiver:String = EmitExpression(fieldAccess.receiver)
			receiver = DebugObjectReceiver(receiver, fieldAccess.receiver.semanticType, fieldAccess.source)
			Return "(" + receiver + "->" + FieldName(fieldAccess.classId, fieldAccess.fieldId) + ")"
		End If
		Local interfaceCast:TCompilerIrInterfaceCast = TCompilerIrInterfaceCast(expression)
		If interfaceCast Then
			If EmbeddedObjectTypes() Then
				Local picoInterface:TCompilerIrInterface = InterfaceById(interfaceCast.interfaceId)
				If EmbeddedInterfaceDescriptorAvailable(picoInterface) Then Return "((BMXEmbeddedObject *)bmx_embedded_interface_cast((void *)" + EmitExpression(interfaceCast.operand) + ", &" + EmbeddedInterfaceDescriptorName(picoInterface) + "))"
				AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoInterfaceCastDescriptorMissing(), interfaceCast.source)
				Return "((BMXEmbeddedObject *)&bmx_embedded_null_object)"
			End If
			Return "((BBOBJECT)bbInterfaceDowncast((BBOBJECT)" + EmitExpression(interfaceCast.operand) + ", (BBINTERFACE)&" + InterfaceDescriptorName(interfaceCast.interfaceId) + "))"
		End If
		Local objectCast:TCompilerIrObjectCast = TCompilerIrObjectCast(expression)
		If objectCast Then
			If EmbeddedObjectTypes() Then
				If objectCast.classId.length Then
					Local picoClass:TCompilerIrClass = ClassById(objectCast.classId)
					If picoClass Then Return "((struct " + ObjectName(picoClass.classId) + " *)bmx_embedded_object_cast((void *)" + EmitExpression(objectCast.operand) + ", &" + EmbeddedTypeDescriptorName(picoClass) + "))"
				End If
				If objectCast.importedClassId.length Then
					Local importedEmbeddedClass:TCompilerIrImportedClass = ImportedClassById(objectCast.importedClassId)
					If importedEmbeddedClass And importedEmbeddedClass.abiName.length Then Return "((struct " + importedEmbeddedClass.abiName + "_obj *)bmx_embedded_object_cast((void *)" + EmitExpression(objectCast.operand) + ", &" + EmbeddedImportedTypeDescriptorName(importedEmbeddedClass) + "))"
				End If
				AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoObjectCastDescriptorMissing(), objectCast.source)
				Return "((BMXEmbeddedObject *)&bmx_embedded_null_object)"
			End If
			If objectCast.classId.length Then
				Local irClass:TCompilerIrClass = ClassById(objectCast.classId)
				If irClass Then Return "((struct " + ObjectName(irClass.classId) + " *)bbObjectDowncast((BBOBJECT)" + EmitExpression(objectCast.operand) + ", (BBClass *)&" + DescriptorName(irClass.classId) + "))"
				AddDiagnostic("BMXC2056", TBccMessages.CBackendObjectCastClassLayoutMissing(objectCast.classId), objectCast.source)
				Return "&bbNullObject"
			End If
			Local importedClass:TCompilerIrImportedClass = ImportedClassById(objectCast.importedClassId)
			If importedClass Then Return "((struct " + importedClass.abiName + "_obj *)bbObjectDowncast((BBOBJECT)" + EmitExpression(objectCast.operand) + ", (BBClass *)&" + importedClass.abiName + "))"
			AddDiagnostic("BMXC2056", TBccMessages.CBackendImportedObjectCastClassAbiRecordMissing(objectCast.importedClassId), objectCast.source)
			Return "&bbNullObject"
		End If
		Local objectStringCast:TCompilerIrObjectStringCast = TCompilerIrObjectStringCast(expression)
		If objectStringCast Then
			If EmbeddedObjectTypes() Then
				Return "bmx_embedded_object_to_string((void *)" + EmitExpression(objectStringCast.operand) + ")"
			End If
			Return "((BBSTRING)bbObjectStringcast((BBOBJECT)" + EmitExpression(objectStringCast.operand) + "))"
		End If
		AddDiagnostic("BMXC2011", TBccMessages.CBackendIrExpressionUnsupported(), expression.source)
		Return "0"
	End Method

	Method EmitTypeFunctionCall:String(call:TCompilerIrCall)
		Local slot:TCompilerIrClassFunctionSlot
		Local slotName:String
		Local irClass:TCompilerIrClass = ClassById(call.classId)
		If irClass Then
			slot = ClassSlot(irClass.classId, call.classSlotId)
			If slot Then slotName = ClassFunctionSlotName(slot)
		Else
			Local importedClass:TCompilerIrImportedClass = ImportedClassById(call.classId)
			If importedClass Then
				For Local candidate:TCompilerIrClassFunctionSlot = EachIn importedClass.functionSlots
					If candidate.slotId = call.classSlotId Then slot = candidate; Exit
				Next
			End If
			If slot Then slotName = slot.slotName
		End If
		If Not slot Or slot.isMethod Or Not slotName.length Then
			AddDiagnostic("BMXC2053", TBccMessages.CBackendTypeFunctionCallSlotNotEmitted(call.classId, call.classSlotId), call.source)
			Return "0"
		End If
		Local receiver:String = EmitExpression(call.receiver)
		receiver = DebugObjectReceiver(receiver, call.receiver.semanticType, call.source)
		Local result:String = receiver + "->clas->" + slotName + "("
		For Local index:Int = 0 Until call.arguments.length
			If index Then result :+ ", "
			result :+ EmitExpression(call.arguments[index])
		Next
		Return result + ")"
	End Method

	Method EmitImportedObjectNew:String(objectNew:TCompilerIrObjectNew)
		Local importedClass:TCompilerIrImportedClass = ImportedClassById(objectNew.importedClassId)
		Local constructor:TCompilerIrImportedConstructor = ImportedConstructorById(objectNew.importedConstructorId)
		If Not importedClass Or Not constructor Then
			AddDiagnostic("BMXC2058", TBccMessages.CBackendImportedObjectConstructionAbiRecordMissing(), objectNew.source)
			Return "&bbNullObject"
		End If
		If EmbeddedObjectTypes() Then
			If objectNew.dynamicClassSource Then
				AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoDynamicImportedObjectAllocationUnsupported(), objectNew.source)
				Return "((struct " + importedClass.abiName + "_obj *)&bmx_embedded_null_object)"
			End If
			If Not constructor.objectNewAbiName.length Then
				AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoImportedConstructorAllocationHelperMissing(), objectNew.source)
				Return "((struct " + importedClass.abiName + "_obj *)&bmx_embedded_null_object)"
			End If
			Local picoResult:String = "((struct " + importedClass.abiName + "_obj *)" + constructor.objectNewAbiName + "("
			For Local index:Int = 0 Until objectNew.arguments.length
				If index Then picoResult :+ ", "
				picoResult :+ EmitExpression(objectNew.arguments[index])
			Next
			Return picoResult + "))"
		End If
		If Not runtimeTypes Then
			AddDiagnostic("BMXC2029", TBccMessages.CBackendImportedObjectAllocationRequiresRuntimeBackend(), objectNew.source)
			Return "0"
		End If
		Local classExpression:String = "(BBClass *)&" + importedClass.abiName
		If objectNew.dynamicClassSource Then classExpression = "((BBOBJECT)" + EmitExpression(objectNew.dynamicClassSource) + ")->clas"
		If constructor.objectNewAbiName.length Then
			Local result:String = "((struct " + importedClass.abiName + "_obj *)" + constructor.objectNewAbiName + "(" + classExpression
			For Local argument:TCompilerIrExpression = EachIn objectNew.arguments
				result :+ ", " + EmitExpression(argument)
			Next
			Return result + "))"
		End If
		Local allocator:String = "bbObjectAtomicNew"
		If importedClass.hasManagedFields Or objectNew.dynamicClassSource Then allocator = "bbObjectNew"
		Return "((struct " + importedClass.abiName + "_obj *)" + allocator + "(" + classExpression + "))"
	End Method

	Method EmitInterfaceCall:String(call:TCompilerIrCall)
		Local irInterface:TCompilerIrInterface = InterfaceById(call.interfaceId)
		Local interfaceMethod:TCompilerIrInterfaceMethod
		Local interfaceMethodIndex:Int = -1
		If irInterface Then
			For Local candidateIndex:Int = 0 Until irInterface.methods.length
				Local candidate:TCompilerIrInterfaceMethod = irInterface.methods[candidateIndex]
				If candidate.slotId = call.interfaceSlotId Then interfaceMethod = candidate; interfaceMethodIndex = candidateIndex; Exit
			Next
		End If
		If Not irInterface Or Not interfaceMethod Then
			AddDiagnostic("BMXC2055", TBccMessages.CBackendInterfaceCallSlotNotEmitted(call.interfaceId, call.interfaceSlotId), call.source)
			Return "0"
		End If
		Local receiver:String = EmitExpression(call.receiver)
		If EmbeddedObjectTypes() Then
			If Not EmbeddedInterfaceDescriptorAvailable(irInterface) Then
				AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoImportedInterfaceDispatchUnsupported(), call.source)
				Return "0"
			End If
			Local pointerType:String = EmbeddedInterfaceFunctionPointerType(interfaceMethod)
			If Not pointerType.length Or interfaceMethodIndex < 0 Then
				AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoInterfaceMethodSignatureUnavailable(), call.source)
				Return "0"
			End If
			receiver = DebugObjectReceiver(receiver, call.receiver.semanticType, call.source)
			Local picoResult:String = "((" + pointerType + ")bmx_embedded_interface_methods((void *)" + receiver + ", &" + EmbeddedInterfaceDescriptorName(irInterface) + ", " + irInterface.methods.length + ")[" + interfaceMethodIndex + "])((BMXEmbeddedObject *)" + receiver
			For Local argument:TCompilerIrExpression = EachIn call.arguments
				picoResult :+ ", " + EmitExpression(argument)
			Next
			Return picoResult + ")"
		End If
		If irInterface.isExternInterface Then
			Local nativeResult:String = "(" + receiver + ")->vtbl->" + InterfaceMethodName(interfaceMethod) + "((" + NativeInterfaceReceiverType(InterfaceById(interfaceMethod.declaringInterfaceId)) + ")" + receiver
			For Local argument:TCompilerIrExpression = EachIn call.arguments
				nativeResult :+ ", " + EmitExpression(argument)
			Next
			Return nativeResult + ")"
		End If
		receiver = DebugObjectReceiver(receiver, call.receiver.semanticType, call.source)
		Local result:String = "((struct " + InterfaceMethodsName(irInterface.interfaceId) + " *)bbObjectInterface((BBOBJECT)" + receiver + ", (BBINTERFACE)&" + InterfaceDescriptorName(irInterface.interfaceId) + "))->" + InterfaceMethodName(interfaceMethod) + "((" + InterfaceReceiverType(irInterface) + ")" + receiver
		For Local argument:TCompilerIrExpression = EachIn call.arguments
			result :+ ", " + EmitExpression(argument)
		Next
		Return result + ")"
	End Method

	Method EmitImportedVirtualCall:String(call:TCompilerIrCall)
		Local receiverClass:TCompilerIrImportedClass = ImportedClassById(call.classId)
		If EmbeddedObjectTypes() And receiverClass And call.objectSlotKind <> IR_OBJECT_SLOT_NONE Then
			Local picoReceiver:String = EmitExpression(call.receiver)
			picoReceiver = DebugObjectReceiver(picoReceiver, call.receiver.semanticType, call.source)
			Select call.objectSlotKind
				Case IR_OBJECT_SLOT_COMPARE
					Return "bmx_embedded_object_compare((void *)" + picoReceiver + ", (void *)" + EmitExpression(call.arguments[0]) + ")"
				Case IR_OBJECT_SLOT_HASH_CODE
					Return "bmx_embedded_object_hash_code((void *)" + picoReceiver + ")"
				Case IR_OBJECT_SLOT_EQUALS
					Return "bmx_embedded_object_equals((void *)" + picoReceiver + ", (void *)" + EmitExpression(call.arguments[0]) + ")"
				Case IR_OBJECT_SLOT_TO_STRING
					Return "bmx_embedded_object_to_string((void *)" + picoReceiver + ")"
				Case IR_OBJECT_SLOT_SEND_MESSAGE
					Return "bmx_embedded_object_send_message((void *)" + picoReceiver + ", (void *)" + EmitExpression(call.arguments[0]) + ", (void *)" + EmitExpression(call.arguments[1]) + ")"
			End Select
			Return CDefaultValue(call.semanticType)
		End If
		If EmbeddedObjectTypes() And receiverClass Then
			Local dispatchIndex:Int = EmbeddedImportedClassSlotIndex(receiverClass, call.classSlotId)
			Local dispatchSlot:TCompilerIrClassFunctionSlot
			If dispatchIndex >= 0 Then dispatchSlot = receiverClass.functionSlots[dispatchIndex]
			Local pointerType:String = EmbeddedSlotFunctionPointerType(dispatchSlot)
			If dispatchIndex < 0 Or Not pointerType.length Or Not receiverClass.abiName.length Then
				AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoImportedVirtualDispatchSlotUnavailable(), call.source)
				Return "0"
			End If
			Local receiver:String = EmitExpression(call.receiver)
			receiver = DebugObjectReceiver(receiver, call.receiver.semanticType, call.source)
			Local declaringClass:TCompilerIrImportedClass = ImportedClassById(dispatchSlot.receiverImportedClassId)
			If Not declaringClass Then declaringClass = ImportedClassById(dispatchSlot.declaringImportedClassId)
			If Not declaringClass Then declaringClass = receiverClass
			Local result:String = "((" + pointerType + ")bmx_embedded_type_methods((void *)" + receiver + ", &" + EmbeddedImportedTypeDescriptorName(receiverClass) + ", " + receiverClass.functionSlots.length + ")[" + dispatchIndex + "])((struct " + declaringClass.abiName + "_obj *)" + receiver
			For Local argument:TCompilerIrExpression = EachIn call.arguments
				result :+ ", " + EmitExpression(argument)
			Next
			Return result + ")"
		End If
		If receiverClass And call.objectSlotKind <> IR_OBJECT_SLOT_NONE Then
			Local receiver:String = EmitExpression(call.receiver)
			receiver = DebugObjectReceiver(receiver, call.receiver.semanticType, call.source)
			Local result:String = receiver + "->clas->" + ObjectSlotName(call.objectSlotKind) + "((BBOBJECT)" + receiver
			For Local argument:TCompilerIrExpression = EachIn call.arguments
				result :+ ", (BBOBJECT)" + EmitExpression(argument)
			Next
			Return result + ")"
		End If
		Local importedMethod:TCompilerIrImportedMethod = ImportedMethodById(call.classSlotId)
		Local declaringClass:TCompilerIrImportedClass
		If importedMethod Then declaringClass = ImportedClassById(importedMethod.declaringImportedClassId)
		If Not receiverClass Or Not importedMethod Or Not declaringClass Then
			AddDiagnostic("BMXC2057", TBccMessages.CBackendImportedVirtualCallSlotAbiRecordMissing(call.classId, call.classSlotId), call.source)
			Return "0"
		End If
		Local receiver:String = EmitExpression(call.receiver)
		receiver = DebugObjectReceiver(receiver, call.receiver.semanticType, call.source)
		Local result:String = receiver + "->clas->" + importedMethod.slotName + "((struct " + declaringClass.abiName + "_obj *)" + receiver
		For Local argument:TCompilerIrExpression = EachIn call.arguments
			result :+ ", " + EmitExpression(argument)
		Next
		Return result + ")"
	End Method

	Method EmitSuperCall:String(call:TCompilerIrCall)
		Local importedDispatchClass:TCompilerIrImportedClass = ImportedClassById(call.classId)
		If importedDispatchClass Then
			Local importedMethod:TCompilerIrImportedMethod = ImportedMethodById(call.classSlotId)
			Local declaringClass:TCompilerIrImportedClass
			If importedMethod Then declaringClass = ImportedClassById(importedMethod.declaringImportedClassId)
			If Not importedMethod Or Not declaringClass Or Not importedMethod.implementationAbiName.length Then
				AddDiagnostic("BMXC2054", TBccMessages.CBackendImportedSuperCallSlotImplementationMissing(call.classId, call.classSlotId), call.source)
				Return "0"
			End If
			Local receiver:String = EmitExpression(call.receiver)
			Local result:String = importedMethod.implementationAbiName + "((struct " + declaringClass.abiName + "_obj *)" + receiver
			For Local argument:TCompilerIrExpression = EachIn call.arguments
				result :+ ", " + EmitExpression(argument)
			Next
			Return result + ")"
		End If
		Local dispatchClass:TCompilerIrClass = ClassById(call.classId)
		Local baseClass:TCompilerIrClass
		If dispatchClass Then baseClass = ClassById(dispatchClass.baseClassId)
		If Not dispatchClass Or Not baseClass Then
			AddDiagnostic("BMXC2054", TBccMessages.CBackendSuperCallDispatchBaseDescriptorMissing(call.classId), call.source)
			Return "0"
		End If
		Local receiver:String = EmitExpression(call.receiver)
		Local result:String
		If EmbeddedObjectTypes() And call.objectSlotKind <> IR_OBJECT_SLOT_NONE Then
			Select call.objectSlotKind
				Case IR_OBJECT_SLOT_COMPARE
					If baseClass.compareFunctionId.length Then Return EmbeddedObjectCompareName(baseClass) + "((void *)" + receiver + ", (void *)" + EmitExpression(call.arguments[0]) + ")"
				Case IR_OBJECT_SLOT_HASH_CODE
					If baseClass.hashCodeFunctionId.length Then Return EmbeddedObjectHashCodeName(baseClass) + "((void *)" + receiver + ")"
				Case IR_OBJECT_SLOT_EQUALS
					If baseClass.equalsFunctionId.length Then Return EmbeddedObjectEqualsName(baseClass) + "((void *)" + receiver + ", (void *)" + EmitExpression(call.arguments[0]) + ")"
				Case IR_OBJECT_SLOT_TO_STRING
					If baseClass.toStringFunctionId.length Then Return EmbeddedObjectToStringName(baseClass) + "((void *)" + receiver + ")"
				Case IR_OBJECT_SLOT_SEND_MESSAGE
					If baseClass.sendMessageFunctionId.length Then Return EmbeddedObjectSendMessageName(baseClass) + "((void *)" + receiver + ", (void *)" + EmitExpression(call.arguments[0]) + ", (void *)" + EmitExpression(call.arguments[1]) + ")"
			End Select
			AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoObjectSuperDispatchUnsupported(), call.source)
			Return CDefaultValue(call.semanticType)
		End If
		If call.objectSlotKind <> IR_OBJECT_SLOT_NONE Then
			result = DescriptorName(dispatchClass.classId) + ".super->" + ObjectSlotName(call.objectSlotKind) + "((BBOBJECT)" + receiver
			If call.arguments.length Then result :+ ", "
			For Local index:Int = 0 Until call.arguments.length
				If index Then result :+ ", "
				result :+ "(BBOBJECT)" + EmitExpression(call.arguments[index])
			Next
			Return result + ")"
		End If
		Local slot:TCompilerIrClassFunctionSlot = ClassSlot(baseClass.classId, call.classSlotId)
		If Not slot Then
			AddDiagnostic("BMXC2054", TBccMessages.CBackendSuperCallSlotNotEmitted(baseClass.classId, call.classSlotId), call.source)
			Return "0"
		End If
		If EmbeddedObjectTypes() Then
			Local picoReceiver:String = receiver
			Local picoReceiverClass:TCompilerIrClass = ClassById(slot.receiverClassId)
			If Not picoReceiverClass Then picoReceiverClass = ClassById(slot.declaringClassId)
			If picoReceiverClass Then picoReceiver = "(struct " + ObjectName(picoReceiverClass.classId) + " *)" + receiver
			Local picoResult:String = FunctionName(slot.functionId) + "(" + picoReceiver
			For Local argument:TCompilerIrExpression = EachIn call.arguments
				picoResult :+ ", " + EmitExpression(argument)
			Next
			Return picoResult + ")"
		End If
		Local receiverArgument:String = receiver
		If slot.receiverClassId.length Then receiverArgument = "(struct " + ObjectName(slot.receiverClassId) + " *)" + receiver
		If slot.receiverImportedClassId.length Then
			Local importedReceiver:TCompilerIrImportedClass = ImportedClassById(slot.receiverImportedClassId)
			If importedReceiver Then receiverArgument = "(struct " + importedReceiver.abiName + "_obj *)" + receiver
		End If
		result = "((struct " + ClassName(baseClass.classId) + " *)" + DescriptorName(dispatchClass.classId) + ".super)->" + ClassFunctionSlotName(slot) + "(" + receiverArgument
		If call.arguments.length Then result :+ ", "
		For Local index:Int = 0 Until call.arguments.length
			If index Then result :+ ", "
			result :+ EmitExpression(call.arguments[index])
		Next
		Return result + ")"
	End Method

	Method CatchCondition:String(guardedCatch:TCompilerIrCatch, exceptionName:String)
		If EmbeddedObjectTypes() Then
			Select guardedCatch.catchKind
				Case IR_CATCH_OBJECT
					Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_OBJECT"
				Case IR_CATCH_STRING
					Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_STRING"
				Case IR_CATCH_ARRAY
					Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_ARRAY"
				Case IR_CATCH_INTERFACE
					If guardedCatch.interfaceId.length Then
						Local picoInterface:TCompilerIrInterface = InterfaceById(guardedCatch.interfaceId)
						If EmbeddedInterfaceDescriptorAvailable(picoInterface) Then Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_OBJECT && bmx_embedded_interface_cast(" + exceptionName + ".value, &" + EmbeddedInterfaceDescriptorName(picoInterface) + ") != &bmx_embedded_null_object"
					End If
				Case IR_CATCH_CLASS
					If guardedCatch.classId.length Then
						Local picoClass:TCompilerIrClass = ClassById(guardedCatch.classId)
						If picoClass Then Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_OBJECT && bmx_embedded_object_cast(" + exceptionName + ".value, &" + EmbeddedTypeDescriptorName(picoClass) + ") != &bmx_embedded_null_object"
					End If
					If guardedCatch.importedClassId.length Then
						Local importedEmbeddedClass:TCompilerIrImportedClass = ImportedClassById(guardedCatch.importedClassId)
						If importedEmbeddedClass And importedEmbeddedClass.abiName.length Then Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_OBJECT && bmx_embedded_object_cast(" + exceptionName + ".value, &" + EmbeddedImportedTypeDescriptorName(importedEmbeddedClass) + ") != &bmx_embedded_null_object"
					End If
			End Select
			AddDiagnostic("BMXC2101", TBccMessages.CBackendPicoCatchTypeUnsupported(guardedCatch.parameterType), guardedCatch.source)
			Return "0"
		End If
		Select guardedCatch.catchKind
			Case IR_CATCH_OBJECT
				Return "1"
			Case IR_CATCH_STRING
				Return "bbObjectStringcast((BBOBJECT)" + exceptionName + ") != (BBOBJECT)&bbEmptyString"
			Case IR_CATCH_ARRAY
				Return "bbObjectArraycast((BBOBJECT)" + exceptionName + ") != &bbEmptyArray"
			Case IR_CATCH_INTERFACE
				Return "bbInterfaceDowncast((BBObject *)" + exceptionName + ", (BBInterface *)&" + InterfaceDescriptorName(guardedCatch.interfaceId) + ") != &bbNullObject"
			Case IR_CATCH_CLASS
				Local descriptor:String
				If guardedCatch.classId.length Then descriptor = DescriptorName(guardedCatch.classId)
				If guardedCatch.importedClassId.length Then
					Local importedClass:TCompilerIrImportedClass = ImportedClassById(guardedCatch.importedClassId)
					If importedClass Then descriptor = importedClass.abiName
				End If
				If descriptor.length Then Return "bbObjectDowncast((BBOBJECT)" + exceptionName + ", (BBClass *)&" + descriptor + ") != &bbNullObject"
		End Select
		AddDiagnostic("BMXC2082", TBccMessages.CBackendCatchTypeRuntimeMatcherMissing(guardedCatch.parameterType), guardedCatch.source)
		Return "0"
	End Method

	Method EmitAssignment:String(assignment:TCompilerIrAssignment, indent:String)
		Local result:String
		Local target:TCompilerIrExpression = assignment.target
		Local materialization:TCompilerIrMaterialize = TCompilerIrMaterialize(target)
		While materialization
			RegisterTemporary(materialization)
			result :+ indent + TemporaryName(materialization.temporaryId) + " = " + EmitExpression(materialization.value) + ";~n"
			result :+ EmitGdbLineDirective(assignment.source, indent)
			preparedTemporaryValues.Insert(materialization.temporaryId, materialization)
			target = materialization.expression
			materialization = TCompilerIrMaterialize(target)
		Wend
		Local valueExpression:TCompilerIrExpression = assignment.value
		materialization = TCompilerIrMaterialize(valueExpression)
		While materialization
			RegisterTemporary(materialization)
			result :+ indent + TemporaryName(materialization.temporaryId) + " = " + EmitExpression(materialization.value) + ";~n"
			result :+ EmitGdbLineDirective(assignment.source, indent)
			preparedTemporaryValues.Insert(materialization.temporaryId, materialization)
			valueExpression = materialization.expression
			materialization = TCompilerIrMaterialize(valueExpression)
		Wend
		Local value:String = EmitExpression(valueExpression)
		Local targetSymbol:TCompilerIrSymbolReference = TCompilerIrSymbolReference(target)
		If assignment.operatorText = "=" And targetSymbol And targetSymbol.isExternal Then
			Local externalGlobal:TCompilerIrExternalGlobal = TCompilerIrExternalGlobal(externalGlobalsById.ValueForKey(targetSymbol.symbolId))
			If externalGlobal And externalGlobal.nativeCallableCast.length Then value = "(" + externalGlobal.nativeCallableCast + ")" + value
		End If
		Local emittedTarget:String = EmitExpression(target)
		If assignment.operatorText.ToLower() = ":mod" And IsFloatingSemanticType(target.semanticType) Then
			If currentModule And currentModule.targetPlatform = "esp32ulp" Then
				Return result + indent + emittedTarget + " = (" + CType(target.semanticType, assignment.source) + ")fmod((double)(" + emittedTarget + "), (double)(" + value + "));~n"
			End If
			Return result + indent + emittedTarget + " = (" + CType(target.semanticType, assignment.source) + ")bbFloatMod((BBDOUBLE)(" + emittedTarget + "), (BBDOUBLE)(" + value + "));~n"
		End If
		Return result + indent + emittedTarget + " " + CAssignmentOperator(assignment.operatorText, assignment.source) + " " + value + ";~n"
	End Method

	Function IsFloatingSemanticType:Int(typeName:String)
		Local normalized:String = typeName.Trim().ToLower()
		Return normalized = "float" Or normalized = "double" Or normalized = "float64"
	End Function

	Function IsPointerSemanticType:Int(typeName:String)
		Return typeName.Trim().ToLower().EndsWith(" ptr")
	End Function

	Method CAssignmentOperator:String(operatorText:String, source:TCompilerSourceLocation)
		Select operatorText.ToLower()
			Case "=" Return "="
			Case ":+" Return "+="
			Case ":-" Return "-="
			Case ":*" Return "*="
			Case ":/" Return "/="
			Case ":&" Return "&="
			Case ":|" Return "|="
			Case ":~~" Return "^="
			Case ":shl" Return "<<="
			Case ":shr", ":sar" Return ">>="
			Case ":mod" Return "%="
		End Select
		AddDiagnostic("BMXC2024", TBccMessages.CBackendAssignmentOperatorUnsupported(operatorText), source)
		Return "="
	End Method

	Method ResetTemporaries()
		temporaryTypes = New TMap
		temporaryAddressValues = New TMap
		temporarySources = New TMap
		temporaryCallableReturns = New TMap
		temporaryCallableParameters = New TMap
		temporaryCallableConventions = New TMap
		temporaryNativeCallableAbiNames = New TMap
		temporaryOrder = New String[0]
		preparedTemporaryValues = New TMap
	End Method

	Method RegisterTemporary(materialization:TCompilerIrMaterialize)
		If Not materialization Or temporaryTypes.Contains(materialization.temporaryId) Then Return
		temporaryTypes.Insert(materialization.temporaryId, materialization.temporaryType)
		If materialization.temporaryIsAddress Then temporaryAddressValues.Insert(materialization.temporaryId, materialization)
		temporarySources.Insert(materialization.temporaryId, materialization.source)
		If materialization.temporaryCallableReturnType.length Then
			temporaryCallableReturns.Insert(materialization.temporaryId, materialization.temporaryCallableReturnType)
			temporaryCallableParameters.Insert(materialization.temporaryId, materialization.temporaryCallableParameters)
			temporaryCallableConventions.Insert(materialization.temporaryId, materialization.temporaryCallableCallingConvention)
		End If
		If materialization.temporaryNativeCallableAbiName.length Then temporaryNativeCallableAbiNames.Insert(materialization.temporaryId, materialization.temporaryNativeCallableAbiName)
		localNames.Insert(materialization.temporaryId, TemporaryName(materialization.temporaryId))
		temporaryOrder :+ [materialization.temporaryId]
	End Method

	Method EmitEmbeddedManagedTemporaryCleanup:String(firstTemporary:Int, indent:String)
		If Not currentEmbeddedRootFrame Or Not currentModule Or Not currentModule.embeddedMulticore Then Return ""
		' Function-wide temporary slots otherwise retain field-read results after use.
		Local result:String
		For Local index:Int = firstTemporary Until temporaryOrder.length
			Local temporaryId:String = temporaryOrder[index]
			Local semanticType:String = String(temporaryTypes.ValueForKey(temporaryId))
			If temporaryAddressValues.Contains(temporaryId) Or String(temporaryCallableReturns.ValueForKey(temporaryId)).length Or Not EmbeddedGcRootStorageType(semanticType) Then Continue
			result :+ indent + TemporaryName(temporaryId) + " = " + CDefaultValue(semanticType) + ";~n"
		Next
		Return result
	End Method

	Method EmitTemporaryDeclarations:String(indent:String)
		Local result:String
		For Local temporaryId:String = EachIn temporaryOrder
			Local semanticType:String = String(temporaryTypes.ValueForKey(temporaryId))
			Local source:TCompilerSourceLocation = TCompilerSourceLocation(temporarySources.ValueForKey(temporaryId))
			Local callableReturnType:String = String(temporaryCallableReturns.ValueForKey(temporaryId))
			Local nativeCallableAbiName:String = String(temporaryNativeCallableAbiNames.ValueForKey(temporaryId))
			If nativeCallableAbiName.length Then
				result :+ indent + "__typeof__(" + nativeCallableAbiName + ") " + TemporaryName(temporaryId) + ";~n"
			Else If callableReturnType.length Then
				Local callableParameters:TCompilerIrParameter[] = TCompilerIrParameter[](temporaryCallableParameters.ValueForKey(temporaryId))
				Local callingConvention:String = String(temporaryCallableConventions.ValueForKey(temporaryId))
				result :+ indent + CCallableFieldDeclaration(callableReturnType, callableParameters, TemporaryName(temporaryId), source, callingConvention) + ";~n"
			Else
				Local pointerSuffix:String
				If temporaryAddressValues.Contains(temporaryId) Then pointerSuffix = " *"
				result :+ indent + CType(semanticType, source) + pointerSuffix + " " + TemporaryName(temporaryId)
				If EmbeddedObjectTypes() And Not pointerSuffix.length And EmbeddedGcRootStorageType(semanticType) Then result :+ " = " + CDefaultValue(semanticType)
				result :+ ";~n"
			End If
		Next
		Return result
	End Method

	Method TemporaryName:String(temporaryId:String)
		Return "bmx_tmp_" + SafeIdentifier(temporaryId)
	End Method

	Method ObjectSlotName:String(slotKind:Int)
		Select slotKind
			Case IR_OBJECT_SLOT_TO_STRING; Return "ToString"
			Case IR_OBJECT_SLOT_COMPARE; Return "Compare"
			Case IR_OBJECT_SLOT_SEND_MESSAGE; Return "SendMessage"
			Case IR_OBJECT_SLOT_HASH_CODE; Return "HashCode"
			Case IR_OBJECT_SLOT_EQUALS; Return "Equals"
		End Select
		Return ""
	End Method

	Method ClassSlot:TCompilerIrClassFunctionSlot(classId:String, slotId:String)
		Local irClass:TCompilerIrClass = ClassById(classId)
		If Not irClass Then Return Null
		For Local slot:TCompilerIrClassFunctionSlot = EachIn irClass.functionSlots
			If slot.slotId = slotId Then Return slot
		Next
		Return Null
	End Method

	Method EmitConversion:String(conversion:TCompilerIrConversion)
		Local operand:String = EmitExpression(conversion.operand)
		If conversion.conversionKind = CONVERSION_POINTER_TO_VAR_REFERENCE Then Return "(*(" + operand + "))"
		If conversion.arrayCastElementEncoding.length Then
			If Not runtimeTypes Then
				AddDiagnostic("BMXC2028", TBccMessages.CBackendManagedArrayConversionRequiresRuntimeBackend(), conversion.source)
				Return "0"
			End If
			Return "bbArrayCastFromObject((BBOBJECT)" + operand + ", " + CQuoted(conversion.arrayCastElementEncoding) + ")"
		End If
		If conversion.conversionKind = CONVERSION_STRING_TO_BYTE_POINTER Then
			If Not runtimeTypes Then
				AddDiagnostic("BMXC2083", TBccMessages.CBackendStringToBytePointerConversionRequiresRuntimeBackend(), conversion.source)
				Return "0"
			End If
			If Not nativeStringScope Then
				AddDiagnostic("BMXC2083", TBccMessages.CBackendStringToBytePointerConversionEscapedCleanupScope(), conversion.source)
				Return "0"
			End If
			Local name:String = "bmx_native_string_" + nextNativeStringId
			nextNativeStringId :+ 1
			Return nativeStringScope.Add(name, operand)
		End If
		If conversion.conversionKind = CONVERSION_OBJECT_TO_BYTE_POINTER Then
			If Not runtimeTypes Then
				AddDiagnostic("BMXC2029", TBccMessages.CBackendManagedTypeFieldStorageConversionRequiresRuntimeBackend(), conversion.source)
				Return "0"
			End If
			Return "((BBBYTE *)bbObjectToFieldOffset((BBObject *)" + operand + "))"
		End If
		If conversion.conversionKind = CONVERSION_ARRAY_TO_POINTER And conversion.arrayToPointerUsesHeapStorage Then
			If EmbeddedArrayTypes() Then
				Return "((" + CType(conversion.semanticType, conversion.source) + ")bmx_embedded_array_data(" + operand + "))"
			End If
			If Not runtimeTypes Then
				AddDiagnostic("BMXC2028", TBccMessages.CBackendManagedArrayStorageConversionRequiresRuntimeBackend(), conversion.source)
				Return "0"
			End If
			Return "((" + CType(conversion.semanticType, conversion.source) + ")BBARRAYDATA(" + operand + ", 1))"
		End If
		If conversion.callableReturnType.length Then
			Return "((" + CCallablePointerType(conversion.callableReturnType, conversion.callableParameters, 1, conversion.source, conversion.callableCallingConvention) + ")(" + operand + "))"
		End If
		If conversion.checkedEnumId.length And currentModule And currentModule.buildMode.ToLower() = "debug" Then
			If Not runtimeTypes Then
				AddDiagnostic("BMXC2077", TBccMessages.CBackendCheckedEnumConversionRequiresRuntimeBackend(), conversion.source)
				Return "0"
			End If
			Local checkedEnum:TCompilerIrEnum = EnumById(conversion.checkedEnumId)
			If Not checkedEnum Or Not checkedEnum.runtimeDescriptor Then
				AddDiagnostic("BMXC2077", TBccMessages.CBackendCheckedEnumConversionDescriptorMissing(), conversion.source)
				Return "0"
			End If
			Return "bbEnumCast_" + checkedEnum.runtimeDescriptor.numericTypeTag + "(" + checkedEnum.runtimeDescriptor.descriptorAbiName + ", " + operand + ")"
		End If
		If conversion.conversionKind = CONVERSION_NUMERIC_TO_STRING Then
			If EmbeddedStringTypes() Then
				Select conversion.operand.semanticType.ToLower()
					Case "byte", "short", "int" Return "bmx_embedded_string_from_int32(" + operand + ")"
					Case "uint" Return "bmx_embedded_string_from_uint32(" + operand + ")"
					Case "long" Return "bmx_embedded_string_from_int64(" + operand + ")"
					Case "ulong" Return "bmx_embedded_string_from_uint64(" + operand + ")"
					Case "size_t" Return "bmx_embedded_string_from_size(" + operand + ")"
					Case "longint" Return "bmx_embedded_string_from_long(" + operand + ")"
					Case "ulongint" Return "bmx_embedded_string_from_ulong(" + operand + ")"
					Case "wparam" Return "bmx_embedded_string_from_ulong(" + operand + ")"
					Case "lparam" Return "bmx_embedded_string_from_long(" + operand + ")"
					Case "float" Return "bmx_embedded_string_from_float_default(" + operand + ")"
					Case "double", "float64" Return "bmx_embedded_string_from_double_default(" + operand + ")"
				End Select
			Else If Not runtimeTypes Then
				AddDiagnostic("BMXC2025", TBccMessages.CBackendNumericToStringConversionRequiresRuntimeBackend(), conversion.source)
				Return "0"
			End If
			Select conversion.operand.semanticType.ToLower()
				Case "byte", "short", "int" Return "bbStringFromInt(" + operand + ")"
				Case "uint" Return "bbStringFromUInt(" + operand + ")"
				Case "long" Return "bbStringFromLong(" + operand + ")"
				Case "ulong" Return "bbStringFromULong(" + operand + ")"
				Case "size_t" Return "bbStringFromSizet(" + operand + ")"
				Case "longint" Return "bbStringFromLongInt(" + operand + ")"
				Case "ulongint" Return "bbStringFromULongInt(" + operand + ")"
				Case "wparam" Return "bbStringFromWParam(" + operand + ")"
				Case "lparam" Return "bbStringFromLParam(" + operand + ")"
				Case "float" Return "bbStringFromFloat(" + operand + ", 0)"
				Case "double", "float64" Return "bbStringFromDouble(" + operand + ", 0)"
			End Select
			AddDiagnostic("BMXC2026", TBccMessages.CBackendNumericTypeStringConversionMappingMissing(conversion.operand.semanticType), conversion.source)
			Return "&bbEmptyString"
		End If
		If conversion.conversionKind = CONVERSION_STRING_TO_NUMERIC Then
			If EmbeddedStringTypes() Then
				Select conversion.semanticType.ToLower()
					Case "byte" Return "((uint8_t)bmx_embedded_string_to_int32(" + operand + "))"
					Case "short" Return "((uint16_t)bmx_embedded_string_to_int32(" + operand + "))"
					Case "int" Return "bmx_embedded_string_to_int32(" + operand + ")"
					Case "uint" Return "bmx_embedded_string_to_uint32(" + operand + ")"
					Case "long" Return "bmx_embedded_string_to_int64(" + operand + ")"
					Case "ulong" Return "bmx_embedded_string_to_uint64(" + operand + ")"
					Case "size_t" Return "bmx_embedded_string_to_size(" + operand + ")"
					Case "longint" Return "bmx_embedded_string_to_long(" + operand + ")"
					Case "ulongint" Return "bmx_embedded_string_to_ulong(" + operand + ")"
					Case "wparam" Return "bmx_embedded_string_to_ulong(" + operand + ")"
					Case "lparam" Return "bmx_embedded_string_to_long(" + operand + ")"
					Case "float" Return "bmx_embedded_string_to_float(" + operand + ")"
					Case "double", "float64" Return "bmx_embedded_string_to_double(" + operand + ")"
				End Select
			Else If Not runtimeTypes Then
				AddDiagnostic("BMXC2025", TBccMessages.CBackendStringToNumericConversionRequiresRuntimeBackend(), conversion.source)
				Return "0"
			End If
			Select conversion.semanticType.ToLower()
				Case "byte" Return "((BBBYTE)bbStringToInt(" + operand + "))"
				Case "short" Return "((BBSHORT)bbStringToInt(" + operand + "))"
				Case "int" Return "bbStringToInt(" + operand + ")"
				Case "uint" Return "bbStringToUInt(" + operand + ")"
				Case "long" Return "bbStringToLong(" + operand + ")"
				Case "ulong" Return "bbStringToULong(" + operand + ")"
				Case "size_t" Return "bbStringToSizet(" + operand + ")"
				Case "longint" Return "bbStringToLongInt(" + operand + ")"
				Case "ulongint" Return "bbStringToULongInt(" + operand + ")"
				Case "wparam" Return "bbStringToWParam(" + operand + ")"
				Case "lparam" Return "bbStringToLParam(" + operand + ")"
				Case "float" Return "bbStringToFloat(" + operand + ")"
				Case "double", "float64" Return "bbStringToDouble(" + operand + ")"
			End Select
			AddDiagnostic("BMXC2027", TBccMessages.CBackendStringConversionTargetMappingMissing(conversion.semanticType), conversion.source)
			Return "0"
		End If
		If conversion.operand And Not conversion.implicitConversion And IsManagedCReferenceType(conversion.operand.semanticType) And IsManagedCReferenceType(conversion.semanticType) Then
			Local sourceType:String = conversion.operand.semanticType.Trim().ToLower()
			Local targetType:String = conversion.semanticType.Trim().ToLower()
			If targetType <> "object" And sourceType <> targetType Then
				AddDiagnostic("BMXC2090", TBccMessages.CBackendManagedNarrowingConversionReachedRawCast(conversion.operand.semanticType, conversion.semanticType), conversion.source)
				Return CDefaultValue(conversion.semanticType)
			End If
		End If
		Return "((" + CType(conversion.semanticType, conversion.source) + ")(" + operand + "))"
	End Method

	Method SymbolName:String(symbolId:String, sourceName:String)
		Local localName:String = String(localNames.ValueForKey(symbolId))
		If localName.length Then Return localName
		Local globalName:String = String(globalNames.ValueForKey(symbolId))
		If globalName.length Then Return globalName
		AddDiagnostic("BMXC2012", TBccMessages.CBackendIrSymbolStorageMissing(sourceName), Null)
		Return "bmx_missing_" + SafeIdentifier(symbolId + "_" + sourceName)
	End Method

	Method FunctionName:String(functionId:String)
		Local result:String = String(functionNames.ValueForKey(functionId))
		If result.length Then Return result
		AddDiagnostic("BMXC2013", TBccMessages.CBackendIrFunctionNameMissing(functionId), Null)
		Return "bmx_missing_function"
	End Method

	Method CType:String(typeName:String, source:TCompilerSourceLocation)
		Local normalized:String = typeName.Trim().ToLower()
		If currentModule And currentModule.targetPlatform = "esp32ulp" Then
			Select normalized
				Case "int128", "float128", "double128"
					AddDiagnostic("BMXC2110", TBccMessages.LpCoreTypeRequiresUnauditedArithmeticHelper(typeName), source)
			End Select
		End If
		If normalized = "__pico_exception" Then Return "BMXEmbeddedException"
		If normalized.EndsWith("]") Then
			If EmbeddedArrayTypes() Then Return "BMXEmbeddedArray *"
			If runtimeTypes Then Return "BBARRAY"
			AddDiagnostic("BMXC2028", TBccMessages.CBackendManagedArrayValueRequiresRuntimeBackend(), source)
			Return "void *"
		End If
		If normalized.StartsWith("closure<") Then
			If EmbeddedObjectTypes() Then Return "BMXEmbeddedClosure *"
			If runtimeTypes Then Return "BBClosure *"
			AddDiagnostic("BMXC2080", TBccMessages.CBackendManagedClosureValueRequiresRuntimeBackend(), source)
			Return "void *"
		End If
		Local irEnum:TCompilerIrEnum = TCompilerIrEnum(enumTypes.ValueForKey(normalized))
		If irEnum Then Return CType(irEnum.underlyingType, source)
		Local irStruct:TCompilerIrStruct = TCompilerIrStruct(structTypes.ValueForKey(normalized))
		If irStruct Then Return "struct " + StructName(irStruct.structId)
		Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructTypes.ValueForKey(normalized))
		If importedStruct Then Return "struct " + importedStruct.abiName
		Local irInterface:TCompilerIrInterface = TCompilerIrInterface(interfaceTypes.ValueForKey(normalized))
		If irInterface Then
			If irInterface.isExternInterface Then Return NativeInterfaceReceiverType(irInterface)
			If EmbeddedObjectTypes() Then Return "BMXEmbeddedObject *"
			If runtimeTypes Then Return "BBOBJECT"
			AddDiagnostic("BMXC2029", TBccMessages.CBackendManagedInterfaceValueRequiresRuntimeBackend(), source)
			Return "void *"
		End If
		If opaqueInterfaceTypes.Contains(normalized) Then
			If EmbeddedObjectTypes() Then Return "BMXEmbeddedObject *"
			If runtimeTypes Then Return "BBOBJECT"
			AddDiagnostic("BMXC2029", TBccMessages.CBackendManagedInterfaceValueRequiresRuntimeBackend(), source)
			Return "void *"
		End If
		Local irClass:TCompilerIrClass = TCompilerIrClass(classTypes.ValueForKey(normalized))
		If irClass Then
			If EmbeddedObjectTypes() Then Return "struct " + ObjectName(irClass.classId) + " *"
			If runtimeTypes Then Return "struct " + ObjectName(irClass.classId) + " *"
			AddDiagnostic("BMXC2029", TBccMessages.CBackendManagedObjectValueRequiresRuntimeBackend(), source)
			Return "void *"
		End If
		Local importedClass:TCompilerIrImportedClass = TCompilerIrImportedClass(importedClassTypes.ValueForKey(normalized))
		If importedClass Then
			If EmbeddedObjectTypes() And importedClass.abiName = "bbObjectClass" Then Return "BMXEmbeddedObject *"
			If EmbeddedObjectTypes() Then Return "struct " + importedClass.abiName + "_obj *"
			If runtimeTypes And importedClass.abiName = "bbObjectClass" Then Return "BBOBJECT"
			If runtimeTypes Then Return "struct " + importedClass.abiName + "_obj *"
			AddDiagnostic("BMXC2029", TBccMessages.CBackendManagedImportedObjectValueRequiresRuntimeBackend(), source)
			Return "void *"
		End If
		If normalized = "object" And EmbeddedObjectTypes() Then Return "BMXEmbeddedObject *"
		If normalized.EndsWith(" ptr") Then
			Local elementName:String = typeName.Trim()[..typeName.Trim().length - 4].Trim()
			If elementName.ToLower() = "byte" Then
				If runtimeTypes Then Return "BBBYTE *"
				Return "void *"
			End If
			If elementName.ToLower() = "void" Then Return "void *"
			Return CType(elementName, source) + " *"
		End If
		If runtimeTypes Then
			Select typeName.ToLower()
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
				Case "wparam" Return "uintptr_t"
				Case "lparam" Return "intptr_t"
				Case "float" Return "BBFLOAT"
				Case "double" Return "BBDOUBLE"
				Case "float64" Return "BBFLOAT64"
				Case "int128" Return "BBINT128"
				Case "float128" Return "BBFLOAT128"
				Case "double128" Return "BBDOUBLE128"
				Case "string" Return "BBSTRING"
				Case "object" Return "BBOBJECT"
			End Select
		End If
		If normalized = "string" And EmbeddedStringTypes() Then Return "const BMXEmbeddedString *"
		If normalized = "string" Then
			AddDiagnostic("BMXC2025", TBccMessages.CBackendManagedStringValueRequiresRuntimeBackend(), source)
			Return "void *"
		End If
		Select typeName.ToLower()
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
			Case "wparam" Return "uintptr_t"
			Case "lparam" Return "intptr_t"
			Case "float" Return "float"
			Case "double", "float64" Return "double"
		End Select
		AddDiagnostic("BMXC2020", TBccMessages.CBackendSemanticTypeScalarAbiMappingMissing(typeName), source)
		Return "int32_t"
	End Method

	Method CParameterDeclaration:String(parameter:TCompilerIrParameter, name:String, source:TCompilerSourceLocation)
		If parameter.callableReturnType.length Then
			Local pointerPrefix:String = "*"
			If parameter.passingMode = PARAMETER_PASS_VAR Then pointerPrefix :+ "*"
			Return CType(parameter.callableReturnType, source) + " (" + CCallingConvention(parameter.callableCallingConvention) + pointerPrefix + name + ")(" + CCallableParameterList(parameter.callableParameters, source) + ")"
		End If
		If parameter.isStaticArray Then Return CType(parameter.staticArrayElementType, source) + " " + name + "[" + parameter.staticArrayLength + "]"
		Local result:String = CType(parameter.semanticType, source)
		If parameter.passingMode = PARAMETER_PASS_VAR Then result :+ " *"
		Return result + " " + name
	End Method

	Method CNativeParameterDeclaration:String(parameter:TCompilerIrParameter, name:String, source:TCompilerSourceLocation)
		If parameter.nativeStringEncoding = NATIVE_STRING_UTF8 Then Return "BBBYTE * " + name
		If parameter.nativeStringEncoding = NATIVE_STRING_UTF16 Then Return "BBChar * " + name
		Return CParameterDeclaration(parameter, name, source)
	End Method

	Method CParameterType:String(parameter:TCompilerIrParameter, source:TCompilerSourceLocation)
		If parameter.callableReturnType.length Then
			Local pointerPrefix:String = "*"
			If parameter.passingMode = PARAMETER_PASS_VAR Then pointerPrefix :+ "*"
			Return CType(parameter.callableReturnType, source) + " (" + CCallingConvention(parameter.callableCallingConvention) + pointerPrefix + ")(" + CCallableParameterList(parameter.callableParameters, source) + ")"
		End If
		If parameter.isStaticArray Then Return CType(parameter.staticArrayElementType, source) + " *"
		Local result:String = CType(parameter.semanticType, source)
		If parameter.passingMode = PARAMETER_PASS_VAR Then result :+ " *"
		Return result
	End Method

	Method CCallablePointerType:String(returnType:String, parameters:TCompilerIrParameter[], pointerDepth:Int, source:TCompilerSourceLocation, callingConvention:String = "c")
		Local pointers:String
		For Local index:Int = 0 Until pointerDepth
			pointers :+ "*"
		Next
		Return CType(returnType, source) + " (" + CCallingConvention(callingConvention) + pointers + ")(" + CCallableParameterList(parameters, source) + ")"
	End Method

	Method CFunctionDeclaration:String(returnType:String, callableReturnType:String, callableReturnParameters:TCompilerIrParameter[], name:String, parameters:String, source:TCompilerSourceLocation, callingConvention:String = "c", callableReturnCallingConvention:String = "c")
		If callableReturnType.length Then
			Return CType(callableReturnType, source) + " (" + CCallingConvention(callableReturnCallingConvention) + "*" + CCallingConvention(callingConvention) + name + "(" + parameters + "))(" + CCallableParameterList(callableReturnParameters, source) + ")"
		End If
		Return CType(returnType, source) + " " + CCallingConvention(callingConvention) + name + "(" + parameters + ")"
	End Method

	Method CFunctionPointerDeclaration:String(returnType:String, callableReturnType:String, callableReturnParameters:TCompilerIrParameter[], name:String, parameters:String, source:TCompilerSourceLocation, callingConvention:String = "c", callableReturnCallingConvention:String = "c")
		If callableReturnType.length Then
			Return CType(callableReturnType, source) + " (" + CCallingConvention(callableReturnCallingConvention) + "*(" + CCallingConvention(callingConvention) + "*" + name + ")(" + parameters + "))(" + CCallableParameterList(callableReturnParameters, source) + ")"
		End If
		Return CType(returnType, source) + " (" + CCallingConvention(callingConvention) + "*" + name + ")(" + parameters + ")"
	End Method

	Method CVariableDeclaration:String(variable:TCompilerIrVariableDeclaration, name:String)
		If variable.callableReturnType.length Then
			Local pointerPrefix:String = "*"
			If variable.isVolatile Then pointerPrefix = "* volatile "
			Return CType(variable.callableReturnType, variable.source) + " (" + CCallingConvention(variable.callableCallingConvention) + pointerPrefix + name + ")(" + CCallableParameterList(variable.callableParameters, variable.source) + ")"
		End If
		Local qualifier:String
		If variable.isVolatile Then qualifier = " volatile"
		Return CType(variable.semanticType, variable.source) + qualifier + " " + name
	End Method

	Method CFieldDeclaration:String(irField:TCompilerIrClassField, name:String)
		If irField.isStaticArray Then Return CType(irField.staticArrayElementType, irField.source) + " " + name + "[" + irField.staticArrayLength + "]"
		If irField.callableReturnType.length Then
			Return CCallableFieldDeclaration(irField.callableReturnType, irField.callableParameters, name, irField.source, irField.callableCallingConvention)
		End If
		Return CType(irField.semanticType, irField.source) + " " + name
	End Method

	Method CCallableFieldDeclaration:String(returnType:String, parameters:TCompilerIrParameter[], name:String, source:TCompilerSourceLocation, callingConvention:String = "c")
		Return CType(returnType, source) + " (" + CCallingConvention(callingConvention) + "*" + name + ")(" + CCallableParameterList(parameters, source) + ")"
	End Method

	Method CallableSentinel:String(returnType:String, parameters:TCompilerIrParameter[], source:TCompilerSourceLocation, callingConvention:String = "c")
		If EmbeddedObjectTypes() Then Return "0"
		If Not runtimeTypes Then
			AddDiagnostic("BMXC2062", TBccMessages.CBackendUnsetCallableValueRequiresRuntimeBackend(), source)
			Return "0"
		End If
		Return "((union { BBFuncPtr source; " + CType(returnType, source) + " (" + CCallingConvention(callingConvention) + "*target)(" + CCallableParameterList(parameters, source) + "); }){ .source = &brl_blitz_NullFunctionError }.target)"
	End Method

	Method EmitClosureCall:String(call:TCompilerIrClosureCall)
		If EmbeddedObjectTypes() Then
			Local picoCallee:String = EmitExpression(call.callee)
			Local picoParameterTypes:String = "BMXEmbeddedObject *"
			For Local picoParameter:TCompilerIrParameter = EachIn call.parameters
				picoParameterTypes :+ ", " + CParameterType(picoParameter, call.source)
			Next
			Local picoInvoke:String = "((" + CType(call.returnType, call.source) + " (*)(" + picoParameterTypes + "))bmx_embedded_closure_assert((void *)" + picoCallee + ")->invoke)(bmx_embedded_closure_assert((void *)" + picoCallee + ")->environment"
			For Local picoArgument:TCompilerIrExpression = EachIn call.arguments
				picoInvoke :+ ", " + EmitExpression(picoArgument)
			Next
			Return picoInvoke + ")"
		End If
		If Not runtimeTypes Then
			AddDiagnostic("BMXC2080", TBccMessages.CBackendManagedClosureInvocationRequiresRuntimeBackend(), call.source)
			Return CDefaultValue(call.returnType)
		End If
		Local callee:String = EmitExpression(call.callee)
		Local parameterTypes:String = "BBOBJECT"
		For Local parameter:TCompilerIrParameter = EachIn call.parameters
			parameterTypes :+ ", " + CParameterType(parameter, call.source)
		Next
		Local invoke:String = "((union { BBFuncPtr source; " + CType(call.returnType, call.source) + " (*target)(" + parameterTypes + "); }){ .source = " + callee + "->invoke }.target)(" + callee + "->environment"
		For Local argument:TCompilerIrExpression = EachIn call.arguments
			invoke :+ ", " + EmitExpression(argument)
		Next
		invoke :+ ")"
		Local nullTest:String = "((BBOBJECT)" + callee + " == (BBOBJECT)&bbNullObject)"
		If call.returnType.ToLower() = "void" Then Return "(" + nullTest + " ? brl_blitz_NullFunctionError() : " + invoke + ")"
		Return "(" + nullTest + " ? (brl_blitz_NullFunctionError(), " + CDefaultValue(call.returnType) + ") : " + invoke + ")"
	End Method

	Function CCallingConvention:String(callingConvention:String)
		If callingConvention.ToLower() = "stdcall" Then Return "__stdcall "
		Return ""
	End Function

	Method CCallableParameterList:String(parameters:TCompilerIrParameter[], source:TCompilerSourceLocation)
		If Not parameters.length Then Return "void"
		Local result:String
		For Local index:Int = 0 Until parameters.length
			If index Then result :+ ", "
			result :+ CParameterType(parameters[index], source)
		Next
		Return result
	End Method

	Method EmitEnumIntrinsic:String(intrinsic:TCompilerIrEnumIntrinsic)
		If intrinsic.intrinsicKind = IR_ENUM_INTRINSIC_ORDINAL And intrinsic.receiver Then Return EmitExpression(intrinsic.receiver)
		If EmbeddedStringTypes() Then
			Local picoEnum:TCompilerIrEnum = EnumById(intrinsic.enumId)
			If Not picoEnum Or picoEnum.isImported Then
				AddDiagnostic("BMXC2076", TBccMessages.CBackendPicoImportedEnumIntrinsicUnsupported(), intrinsic.source)
				Return "0"
			End If
			Local descriptor:String = "&" + EmbeddedEnumDescriptorName(picoEnum)
			Select intrinsic.intrinsicKind
				Case IR_ENUM_INTRINSIC_VALUES
					Return "bmx_embedded_enum_values(" + descriptor + ")"
				Case IR_ENUM_INTRINSIC_TO_STRING
					If intrinsic.receiver Then Return "bmx_embedded_enum_to_string(" + descriptor + ", (uint64_t)(" + EmitExpression(intrinsic.receiver) + "))"
				Case IR_ENUM_INTRINSIC_TRY_CONVERT
					If intrinsic.arguments.length = 2 Then Return "bmx_embedded_enum_try_convert(" + descriptor + ", (uint64_t)(" + EmitExpression(intrinsic.arguments[0]) + "), (void *)(" + EmitExpression(intrinsic.arguments[1]) + "))"
				Case IR_ENUM_INTRINSIC_FROM_STRING
					If intrinsic.arguments.length = 1 Then Return "((" + CType(picoEnum.underlyingType, intrinsic.source) + ")bmx_embedded_enum_from_string(" + descriptor + ", " + EmitExpression(intrinsic.arguments[0]) + "))"
			End Select
			AddDiagnostic("BMXC2076", TBccMessages.CBackendPicoEnumIntrinsicShapeInvalid(), intrinsic.source)
			Return "0"
		End If
		If Not runtimeTypes Then
			AddDiagnostic("BMXC2076", TBccMessages.CBackendEnumIntrinsicRequiresRuntimeBackend(), intrinsic.source)
			Return "0"
		End If
		Local irEnum:TCompilerIrEnum = EnumById(intrinsic.enumId)
		If Not irEnum Or Not irEnum.runtimeDescriptor Then
			AddDiagnostic("BMXC2076", TBccMessages.CBackendEnumIntrinsicDescriptorMissing(), intrinsic.source)
			Return "0"
		End If
		Local enumDescriptor:TCompilerIrEnumRuntimeDescriptor = irEnum.runtimeDescriptor
		Select intrinsic.intrinsicKind
			Case IR_ENUM_INTRINSIC_ORDINAL
				If intrinsic.receiver Then Return EmitExpression(intrinsic.receiver)
			Case IR_ENUM_INTRINSIC_VALUES
				Return "bbEnumValues(" + enumDescriptor.descriptorAbiName + ")"
			Case IR_ENUM_INTRINSIC_TO_STRING
				If intrinsic.receiver Then Return enumDescriptor.toStringAbiName + "(" + EmitExpression(intrinsic.receiver) + ")"
			Case IR_ENUM_INTRINSIC_TRY_CONVERT
				If intrinsic.arguments.length = 2 Then Return enumDescriptor.tryConvertAbiName + "(" + EmitExpression(intrinsic.arguments[0]) + ", " + EmitExpression(intrinsic.arguments[1]) + ")"
			Case IR_ENUM_INTRINSIC_FROM_STRING
				If intrinsic.arguments.length = 1 Then Return enumDescriptor.fromStringAbiName + "(" + EmitExpression(intrinsic.arguments[0]) + ")"
		End Select
		AddDiagnostic("BMXC2076", TBccMessages.CBackendEnumIntrinsicShapeInvalid(), intrinsic.source)
		Return "0"
	End Method

	Method ClassById:TCompilerIrClass(classId:String)
		Return TCompilerIrClass(classesById.ValueForKey(classId))
	End Method

	Method EnumById:TCompilerIrEnum(enumId:String)
		Return TCompilerIrEnum(enumsById.ValueForKey(enumId))
	End Method

	Method ImportedClassById:TCompilerIrImportedClass(importedClassId:String)
		Return TCompilerIrImportedClass(importedClassesById.ValueForKey(importedClassId))
	End Method

	Method StructById:TCompilerIrStruct(structId:String)
		Return TCompilerIrStruct(structsById.ValueForKey(structId))
	End Method

	Method ImportedStructRoutineById:TCompilerIrImportedStructRoutine(routineId:String)
		Return TCompilerIrImportedStructRoutine(importedStructRoutinesById.ValueForKey(routineId))
	End Method

	Method ImportedMethodById:TCompilerIrImportedMethod(methodId:String)
		Return TCompilerIrImportedMethod(importedMethodsById.ValueForKey(methodId))
	End Method

	Method ImportedConstructorById:TCompilerIrImportedConstructor(constructorId:String)
		Return TCompilerIrImportedConstructor(importedConstructorsById.ValueForKey(constructorId))
	End Method

	Method InterfaceById:TCompilerIrInterface(interfaceId:String)
		Return TCompilerIrInterface(interfacesById.ValueForKey(interfaceId))
	End Method

	Method FunctionById:TCompilerIrFunction(functionId:String)
		For Local routine:TCompilerIrFunction = EachIn currentModule.functions
			If routine.functionId = functionId Then Return routine
		Next
		Return Null
	End Method

	Method ClassName:String(classId:String)
		Return String(classNames.ValueForKey(classId))
	End Method

	Method ObjectName:String(classId:String)
		Return String(objectNames.ValueForKey(classId))
	End Method

	Method DescriptorName:String(classId:String)
		Return String(descriptorNames.ValueForKey(classId))
	End Method

	Method ConstructorName:String(classId:String)
		Return String(constructorNames.ValueForKey(classId))
	End Method

	Method ObjectNewHelperName:String(functionId:String)
		Local name:String = FunctionName(functionId) + "_ObjectNew"
		Local routine:TCompilerIrFunction = FunctionById(functionId)
		If routine And routine.ownerClassId.length Then
			Local irClass:TCompilerIrClass = ClassById(routine.ownerClassId)
			If irClass And irClass.isPublished And Not name.StartsWith("_") Then name = "_" + name
		End If
		Return name
	End Method

	Method FieldName:String(classId:String, fieldId:String)
		Return String(fieldNames.ValueForKey(classId + "." + fieldId))
	End Method

	Method StructName:String(structId:String)
		Return String(structNames.ValueForKey(structId))
	End Method

	Method StructFieldName:String(structId:String, fieldId:String)
		Return String(structFieldNames.ValueForKey(structId + "." + fieldId))
	End Method

	Method StructNewHelperName:String(structId:String, constructorFunctionId:String)
		Local irStruct:TCompilerIrStruct = TCompilerIrStruct(structsById.ValueForKey(structId))
		If irStruct And (irStruct.isPublished Or irStruct.hasStableLocalAbi) Then
			If constructorFunctionId.length Then
				Local constructor:TCompilerIrFunction = FunctionById(constructorFunctionId)
				If constructor And constructor.abiName.length Then Return constructor.abiName + "_ObjectNew"
			End If
			Return irStruct.abiName + "_New_ObjectNew"
		End If
		Local ownerIdentity:String = structId
		If irStruct And irStruct.abiName.length Then ownerIdentity = irStruct.abiName
		Local suffix:String = ownerIdentity + "_default"
		If constructorFunctionId.length Then suffix = ownerIdentity + "_" + constructorFunctionId
		Return "bmx_struct_new_" + SafeIdentifier(suffix)
	End Method

	Method StructImplicitConstructorName:String(irStruct:TCompilerIrStruct)
		If irStruct.isPublished Then Return "_" + irStruct.abiName + "_New"
		Return irStruct.abiName + "_New"
	End Method

	Function ConstructorFunctionId:String(constructor:TCompilerIrFunction)
		If constructor Then Return constructor.functionId
		Return ""
	End Function

	Function CQuoted:String(value:String)
		Return Chr(34) + value.Replace("\", "\\").Replace(Chr(34), "\" + Chr(34)) + Chr(34)
	End Function

	Method CLiteral:String(text:String, source:TCompilerSourceLocation)
		Local value:String = text.Trim()
		Select value.ToLower()
			Case "true" Return "1"
			Case "false" Return "0"
		End Select
		Local colon:Int = value.Find(":")
		If colon >= 0 Then value = value[..colon]
		If value.StartsWith("$") Then Return "0x" + value[1..]
		If value.StartsWith("%") Then
			AddDiagnostic("BMXC2024", TBccMessages.CBackendBinaryLiteralRequiresCanonicalLowering(), source)
			Return "0"
		End If
		If value.EndsWith("!") Or value.EndsWith("#") Then value = value[..value.length - 1]
		Local digitStart:Int
		If value.StartsWith("+") Or value.StartsWith("-") Then digitStart = 1
		Local decimalInteger:Int = digitStart < value.length
		For Local index:Int = digitStart Until value.length
			If value[index] < 48 Or value[index] > 57 Then
				decimalInteger = False
				Exit
			End If
		Next
		If decimalInteger Then
			Local firstDigit:Int = digitStart
			While firstDigit + 1 < value.length And value[firstDigit] = 48
				firstDigit :+ 1
			Wend
			If firstDigit > digitStart Then value = value[..digitStart] + value[firstDigit..]
		End If
		For Local index:Int = 0 Until value.length
			Local character:Int = value[index]
			If (character >= 48 And character <= 57) Or character = 43 Or character = 45 Or character = 46 Or character = 69 Or character = 101 Then Continue
			AddDiagnostic("BMXC2021", TBccMessages.CBackendLiteralUnsupported(text), source)
			Return "0"
		Next
		Return value
	End Method

	Method CUnaryOperator:String(operatorText:String, source:TCompilerSourceLocation)
		Select operatorText.ToLower()
			Case "+", "-" Return operatorText
			Case "not" Return "!"
			Case "~~" Return "~~"
			Case "sizeof" Return "sizeof "
			Case "alignof" Return "__alignof__ "
		End Select
		AddDiagnostic("BMXC2022", TBccMessages.CBackendUnaryOperatorUnsupported(operatorText), source)
		Return ""
	End Method

	Method CBinaryOperator:String(operatorText:String, source:TCompilerSourceLocation)
		Select operatorText.ToLower()
			Case "+", "-", "*", "/", "<", "<=", ">", ">=", "|", "&" Return operatorText
			Case "~~" Return "^"
			Case "=" Return "=="
			Case "<>" Return "!="
			Case "mod" Return "%"
			Case "shl" Return "<<"
			Case "shr", "sar" Return ">>"
			Case "and" Return "&&"
			Case "or" Return "||"
			Case "xor" Return "^"
		End Select
		AddDiagnostic("BMXC2023", TBccMessages.CBackendBinaryOperatorUnsupported(operatorText), source)
		Return "+"
	End Method

	Method LocalName:String(symbolId:String, sourceName:String)
		If currentModule And currentModule.gdbDebug And sourceName.length And Not GdbReservedIdentifier(sourceName) Then
			Local count:Int = Int(String(gdbLocalNameCounts.ValueForKey(sourceName.ToLower())))
			If count = 1 And SafeIdentifier(sourceName) = sourceName Then
				gdbLocalAliases.Insert(sourceName, sourceName)
				Return "bmx_gdb_name_" + sourceName
			End If
		End If
		Return "bmx_" + SafeIdentifier(symbolId + "_" + sourceName)
	End Method

	Method GdbReservedIdentifier:Int(name:String)
		If CReservedIdentifier(name) Or gdbReservedNames.Contains(name) Then Return True
		If name.ToLower().StartsWith("bmx_") Or name.StartsWith("__") Then Return True
		If name.StartsWith("bb") Or name.StartsWith("BB") Or name.StartsWith("_bb") Or name.StartsWith("BMX") Or name.StartsWith("GC_") Or name.StartsWith("brl_blitz_") Then Return True
		Select name
			Case "size_t", "ssize_t", "ptrdiff_t", "intptr_t", "uintptr_t", "int8_t", "uint8_t", "int16_t", "uint16_t", "int32_t", "uint32_t", "int64_t", "uint64_t", "FILE"
				Return True
			Case "main", "setjmp", "_setjmp", "longjmp", "memcpy", "memmove", "memset", "malloc", "free", "pow", "powf", "fmod", "fmodf"
				Return True
		End Select
		Return False
	End Method

	Function CReservedIdentifier:Int(value:String)
		Select value.ToLower()
			Case "alignas", "alignof", "asm", "auto", "bool", "break", "case", "char", "complex", "const", "continue", "default", "do", "double", "else", "enum", "extern", "false", "float", "for", "goto", "if", "imaginary", "inline", "int", "long", "null", "register", "restrict", "return", "short", "signed", "sizeof", "static", "struct", "switch", "true", "typedef", "typeof", "union", "unsigned", "void", "volatile", "while", "_alignas", "_alignof", "_atomic", "_bool", "_complex", "_generic", "_imaginary", "_noreturn", "_static_assert", "_thread_local"
				Return True
		End Select
		Return False
	End Function

	Function SafeIdentifier:String(value:String)
		Local result:String
		For Local index:Int = 0 Until value.length
			Local character:Int = value[index]
			If (character >= 48 And character <= 57) Or (character >= 65 And character <= 90) Or (character >= 97 And character <= 122) Or character = 95 Then
				result :+ Chr(character)
			Else
				result :+ "_"
			End If
		Next
		If Not result.length Then result = "unnamed"
		If result[0] >= 48 And result[0] <= 57 Then result = "_" + result
		Return result
	End Function

	Method AddDiagnostic(code:String, message:String, source:TCompilerSourceLocation)
		If source Then
			diagnostics :+ [TCompilerDiagnostic.Create(code, message, source.path, source.span, source.line, source.column)]
		Else
			diagnostics :+ [TCompilerDiagnostic.Create(code, message)]
		End If
	End Method

	Method AddDiagnostic(code:String, message:TLocalisedMessage, source:TCompilerSourceLocation)
		If source Then
			diagnostics :+ [TCompilerDiagnostic.Create(code, message, source.path, source.span, source.line, source.column)]
		Else
			diagnostics :+ [TCompilerDiagnostic.Create(code, message)]
		End If
	End Method
End Type
