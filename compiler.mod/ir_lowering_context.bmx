' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import BRL.Map
Import BlitzMax.Language
Import "compiler_diagnostic.bmx"
Import "compiler_options.bmx"
Import "abi_naming.bmx"
Import "ir_model.bmx"
Import "generic_application_plan.bmx"
Import "bcc_messages.generated.bmx"

Type TCompilerIrLoweringProfile
	Field initializationMilliseconds:Int
	Field inputMilliseconds:Int
	Field genericReferenceMilliseconds:Int
	Field typeShellMilliseconds:Int
	Field functionShellMilliseconds:Int
	Field closureMilliseconds:Int
	Field interfaceMilliseconds:Int
	Field bodyMilliseconds:Int
	Field finalizationMilliseconds:Int
	Field documentCount:Int
	Field interfaceCount:Int
End Type

Type TCompilerLoopLoweringContext
	Field parent:TCompilerLoopLoweringContext
	Field loopId:String
	Field sourceLabel:String
	Field owner:TCompilerIrStatement
	Field usingDepth:Int
	Field tryDepth:Int
	Field cleanupDepth:Int
	Field continueCleanupDepth:Int
End Type

Type TCompilerClosureCapturePlan
	Field ownerSymbol:TSymbol
	Field storageScope:TScope
	Field activationScoped:Int
	Field iterationScoped:Int
	Field catchScoped:Int
	Field parentPlan:TCompilerClosureCapturePlan
	Field parentField:TCompilerIrClassField
	Field needsParent:Int
	Field environmentClass:TCompilerIrClass
	Field environmentSymbolId:String
	Field captures:TSymbol[] = New TSymbol[0]
	Field fieldsBySymbol:TMap = New TMap
	Field capturesSelf:Int
	Field selfType:TSemanticType
	Field selfField:TCompilerIrClassField
End Type

Const SEQUENCE_FUSION_FILTER:Int = 1
Const SEQUENCE_FUSION_MAP:Int = 2
Const SEQUENCE_FUSION_TAKE:Int = 3
Const SEQUENCE_FUSION_SKIP:Int = 4
Const SEQUENCE_FUSION_TAKE_WHILE:Int = 5
Const SEQUENCE_FUSION_SKIP_WHILE:Int = 6

Const SEQUENCE_FUSION_FOLD:Int = 1
Const SEQUENCE_FUSION_COUNT:Int = 2
Const SEQUENCE_FUSION_ANY:Int = 3
Const SEQUENCE_FUSION_ALL:Int = 4
Const SEQUENCE_FUSION_FIRST_OR_NONE:Int = 5
Const SEQUENCE_FUSION_FOR_EACH:Int = 6
Const SEQUENCE_FUSION_TO_ARRAY:Int = 7
Const SEQUENCE_FUSION_LAST_OR_NONE:Int = 8

' A conservative, typed description of a directly visible BRL.Sequence query.
' It is discarded unless the complete source/operator/terminal chain is known.
Type TCompilerSequenceFusionStage
	Field kind:Int
	Field argument:TBoundExpression
	Field inputType:TSemanticType
	Field outputType:TSemanticType
	Field parameter:TCompilerIrParameter
	Field counterSymbolId:String
	Field stateSymbolId:String
End Type

Type TCompilerSequenceFusionPlan
	Field source:TBoundExpression
	Field sourceElementType:TSemanticType
	Field stages:TCompilerSequenceFusionStage[] = New TCompilerSequenceFusionStage[0]
	Field terminalKind:Int
	Field terminalArguments:TBoundExpression[] = New TBoundExpression[0]
	Field terminalParameters:TCompilerIrParameter[] = New TCompilerIrParameter[0]
	Field resultType:TSemanticType
End Type

Type TCompilerIrLoweringContext Abstract
	Field analysis:TLanguageAnalysis
	Field options:TCompilerOptions
	Field genericPlan:TCompilerGenericApplicationPlan
	Field result:TCompilerIrModule
	Field diagnostics:TCompilerDiagnostic[] = New TCompilerDiagnostic[0]
	Field functionsBySymbol:TMap = New TMap
	Field externalFunctionsBySymbol:TMap = New TMap
	Field genericFunctionsBySpecialization:TMap = New TMap
	Field externalGlobalsBySymbol:TMap = New TMap
	Field genericStaticGlobalsByKey:TMap = New TMap
	Field stringLiteralsByValue:TMap = New TMap
	Field enumsBySymbol:TMap = New TMap
	Field structsBySymbol:TMap = New TMap
	Field structFieldsBySymbol:TMap = New TMap
	Field completedStructLayouts:TMap = New TMap
	Field visitingStructLayouts:TMap = New TMap
	Field structSymbols:TSymbol[] = New TSymbol[0]
	Field importedStructsBySymbol:TMap = New TMap
	Field importedStructsByAbiName:TMap = New TMap
	Field genericStructsByTypeName:TMap = New TMap
	Field importedStructFieldsBySymbol:TMap = New TMap
	Field importedStructRoutinesBySymbol:TMap = New TMap
	Field completedImportedStructLayouts:TMap = New TMap
	Field visitingImportedStructLayouts:TMap = New TMap
	Field classesBySymbol:TMap = New TMap
	Field directMethodLayoutSymbols:TMap = New TMap
	Field importedClassesBySymbol:TMap = New TMap
	Field importedClassesByAbiName:TMap = New TMap
	Field genericClassesByTypeName:TMap = New TMap
	Field importedFieldsBySymbol:TMap = New TMap
	Field importedMethodsBySymbol:TMap = New TMap
	Field importedConstructorsBySymbol:TMap = New TMap
	Field inheritedConstructorsByClass:TMap = New TMap
	Field classSymbols:TSymbol[] = New TSymbol[0]
	Field interfacesBySymbol:TMap = New TMap
	Field interfacesByAbiName:TMap = New TMap
	Field genericInterfacesByTypeName:TMap = New TMap
	Field importedBySpecialization:TMap = New TMap
	Field sourceRuntimeLayoutSymbolsByAbi:TMap = New TMap
	Field interfaceSymbols:TSymbol[] = New TSymbol[0]
	Field interfaceMethodsByInterface:TMap = New TMap
	Field interfaceMethodSymbols:TMap = New TMap
	Field abstractInterfaceFunctionsByMethod:TMap = New TMap
	Field completedInterfaceLayouts:TMap = New TMap
	Field fieldsBySymbol:TMap = New TMap
	Field slotsByRoutineSymbol:TMap = New TMap
	Field completedClassLayouts:TMap = New TMap
	Field completedClassRoutines:TMap = New TMap
	Field symbolsById:TMap = New TMap
	Field byReferenceSymbols:TMap = New TMap
	Field closureCapturePlans:TCompilerClosureCapturePlan[] = New TCompilerClosureCapturePlan[0]
	Field closureCapturePlansByOwner:TMap = New TMap
	Field closureCapturePlansByLiteral:TMap = New TMap
	Field closureCapturePlansByScope:TMap = New TMap
	Field closureCapturePlansBySymbol:TMap = New TMap
	Field moduleClosureCapturePlan:TCompilerClosureCapturePlan
	Field nextFunctionId:Int
	Field nextImportedSlotId:Int
	Field nextExternalFunctionId:Int
	Field nextExternalGlobalId:Int
	Field nextStringLiteralId:Int
	Field nextEnumId:Int
	Field nextStructId:Int
	Field nextImportedStructId:Int
	Field nextImportedStructFieldId:Int
	Field nextImportedStructRoutineId:Int
	Field nextClassId:Int
	Field nextImportedClassId:Int
	Field nextImportedFieldId:Int
	Field nextImportedMethodId:Int
	Field nextImportedConstructorId:Int
	Field nextInterfaceId:Int
	Field nextSymbolId:Int
	Field nextGlobalSymbolId:Int
	Field nextTemporaryId:Int
	Field nextLoopId:Int
	Field nextUsingId:Int
	Field routineSymbols:TSymbol[] = New TSymbol[0]
	Field currentReceiver:TCompilerIrParameter
	Field currentRoutine:TCompilerIrFunction
	Field currentRoutineSymbol:TSymbol
	Field currentIncomingClosureCapturePlan:TCompilerClosureCapturePlan
	Field currentOwnedClosureCapturePlan:TCompilerClosureCapturePlan
	Field currentClass:TCompilerIrClass
	Field currentStruct:TCompilerIrStruct
	Field currentLoop:TCompilerLoopLoweringContext
	Field preserveStructLValue:Int
	Field expressionOverrides:TMap = New TMap
	Field activeTryBodyDepth:Int
	Field activeYieldExceptionFrameDepth:Int
	Field activeTryFinallyBlocks:TCompilerIrBlock[] = New TCompilerIrBlock[0]
	Field activeReturnCleanupSteps:TCompilerIrCleanupStep[] = New TCompilerIrCleanupStep[0]
	Field activeUsingBodyDepth:Int
	Field documents:TSourceDocumentModel[] = New TSourceDocumentModel[0]
	Field navigators:TSyntaxNavigator[] = New TSyntaxNavigator[0]
	Field debugSourcesByPath:TMap = New TMap
	Field compilationNoDebug:Int

	Method CanonicalSemanticTypeName:String(value:TSemanticType)
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(value)
		If builtin Then Return builtin.name.ToLower()
		Local pointer:TPointerSemanticType = TPointerSemanticType(value)
		If pointer Then Return CanonicalSemanticTypeName(pointer.elementType) + " ptr"
		Local arrayType:TArraySemanticType = TArraySemanticType(value)
		If arrayType Then Return CanonicalSemanticTypeName(arrayType.elementType) + "[" + arrayType.rank + "]"
		Local fixedArrayType:TStaticArraySemanticType = TStaticArraySemanticType(value)
		If fixedArrayType Then Return "staticarray " + CanonicalSemanticTypeName(fixedArrayType.elementType) + "[" + fixedArrayType.length + "]"
		Local callable:TCallableSemanticType = TCallableSemanticType(value)
		If callable Then
			Local callableName:String = "callable " + callable.callingConvention + " "
			If callable.returnType Then callableName :+ CanonicalSemanticTypeName(callable.returnType) Else callableName :+ "void"
			callableName :+ "("
			For Local index:Int = 0 Until callable.parameterTypes.length
				If index Then callableName :+ ","
				If index < callable.parameterModes.length And callable.parameterModes[index] = PARAMETER_PASS_VAR Then callableName :+ "var:"
				callableName :+ CanonicalSemanticTypeName(callable.parameterTypes[index])
			Next
			Return callableName + ")"
		End If
		Local closure:TClosureSemanticType = TClosureSemanticType(value)
		If closure And closure.signature Then
			Local closureName:String = "closure "
			If closure.signature.returnType Then closureName :+ CanonicalSemanticTypeName(closure.signature.returnType) Else closureName :+ "void"
			closureName :+ "("
			For Local index:Int = 0 Until closure.signature.parameterTypes.length
				If index Then closureName :+ ","
				If index < closure.signature.parameterModes.length And closure.signature.parameterModes[index] = PARAMETER_PASS_VAR Then closureName :+ "var:"
				closureName :+ CanonicalSemanticTypeName(closure.signature.parameterTypes[index])
			Next
			Return closureName + ")"
		End If
		Local named:TNamedSemanticType = TNamedSemanticType(value)
		If Not named Or Not named.symbol Then Return TypeName(value).ToLower()
		Local moduleName:String = named.symbol.originModule
		' Quoted imported generic declarations may retain the relative import token
		' as semantic provenance. Their attached canonical artifact owns the stable
		' source identity used by specialization keys and generic routine matching.
		If named.symbol.genericTemplateArtifact And named.symbol.genericTemplateArtifact.identity Then moduleName = named.symbol.genericTemplateArtifact.identity.moduleName
		If Not moduleName.length And named.symbol.isImported And named.symbol.originPath.length Then moduleName = "source:" + named.symbol.originPath.Replace("\", "/")
		If Not moduleName.length And analysis And analysis.model Then moduleName = analysis.model.moduleName
		If Not moduleName.length And analysis And analysis.syntaxTree And analysis.syntaxTree.source Then moduleName = "source:" + analysis.syntaxTree.source.path.Replace("\", "/")
		If Not moduleName.length And named.symbol.originPath.length Then moduleName = "source:" + named.symbol.originPath.Replace("\", "/")
		Local result:String = moduleName.ToLower() + "::" + named.symbol.QualifiedName().ToLower()
		If named.typeArguments.length Then
			result :+ "<"
			For Local index:Int = 0 Until named.typeArguments.length
				If index Then result :+ ","
				result :+ CanonicalSemanticTypeName(named.typeArguments[index])
			Next
			result :+ ">"
		End If
		Return result
	End Method

	Method EnsureImportedEnum:TCompilerIrEnum(symbol:TSymbol)
		If Not symbol Or symbol.kind <> SYMBOL_ENUM Or Not symbol.isImported Then Return Null
		Local existing:TCompilerIrEnum = TCompilerIrEnum(enumsBySymbol.ValueForKey(symbol))
		If existing Then Return existing
		Local named:TNamedSemanticType = TNamedSemanticType(symbol.declaredType)
		If Not named Then
			AddUnsupported("BMXC1102", TBccMessages.IrLoweringImportedEnumHasNoResolvedSemanticType(symbol.QualifiedName()), symbol.declaration)
			Return Null
		End If
		Local record:TInterfaceRecord = symbol.interfaceRecord
		Local underlyingType:TSemanticType
		If record And record.baseTypeSyntax Then underlyingType = analysis.model.TypeOf(record.baseTypeSyntax)
		If Not IsSupportedEnumUnderlyingType(underlyingType) Then
			AddUnsupported("BMXC1102", TBccMessages.IrLoweringImportedEnumUnderlyingTypeUnsupported(symbol.QualifiedName()), symbol.declaration)
			Return Null
		End If
		If Not symbol.externalName.length Then
			AddUnsupported("BMXC1102", TBccMessages.IrLoweringImportedEnumInterfaceAbiIdentityMissing(symbol.QualifiedName()), symbol.declaration)
			Return Null
		End If
		Local irEnum:TCompilerIrEnum = New TCompilerIrEnum
		irEnum.enumId = "en" + nextEnumId
		nextEnumId :+ 1
		irEnum.name = symbol.name
		irEnum.semanticType = TypeName(symbol.declaredType)
		irEnum.underlyingType = TypeName(underlyingType)
		irEnum.abiName = symbol.externalName
		irEnum.visibility = symbol.visibility
		irEnum.isFlags = record And record.flags.Contains("F")
		irEnum.isImported = True
		irEnum.originModule = symbol.originModule
		irEnum.source = SourceForSymbol(symbol)
		For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
			If Not member Or member.kind <> SYMBOL_ENUM_MEMBER Then Continue
			Local constant:TConstantValue = analysis.model.SymbolConstantValue(member)
			If Not constant Or constant.kind <> CONSTANT_VALUE_INTEGER Then
				AddUnsupported("BMXC1102", TBccMessages.IrLoweringImportedEnumMemberHasNoIntegralConstantValue(member.name), member.declaration)
				Continue
			End If
			Local value:TCompilerIrEnumValue = New TCompilerIrEnumValue
			value.name = member.name
			value.integerValue = constant.integerValue
			value.source = SourceForSymbol(member)
			irEnum.values :+ [value]
		Next
		ConfigureEnumRuntime(irEnum, False)
		enumsBySymbol.Insert(symbol, irEnum)
		result.enums :+ [irEnum]
		Return irEnum
	End Method

	Method ConfigureEnumRuntime(irEnum:TCompilerIrEnum, ownsRuntimeData:Int)
		If Not irEnum Then Return
		Local descriptor:TCompilerIrEnumRuntimeDescriptor = New TCompilerIrEnumRuntimeDescriptor
		descriptor.runtimeName = irEnum.name
		descriptor.numericTypeTag = EnumRuntimeTypeTag(irEnum.underlyingType)
		descriptor.arrayTypeEncoding = "/" + irEnum.name
		descriptor.descriptorAbiName = irEnum.abiName + "_BBEnum_impl"
		descriptor.descriptorStorageAbiName = irEnum.abiName + "_BBEnum"
		descriptor.valuesAbiName = irEnum.abiName + "_values"
		descriptor.debugScopeAbiName = irEnum.abiName + "_scope"
		If irEnum.isFlags Then descriptor.maskAbiName = "bbEnum" + irEnum.abiName + "_Mask"
		descriptor.toStringAbiName = irEnum.abiName + "_ToString"
		descriptor.tryConvertAbiName = irEnum.abiName + "_TryConvert"
		descriptor.fromStringAbiName = irEnum.abiName + "_FromString"
		irEnum.runtimeDescriptor = descriptor
		If Not ownsRuntimeData Then Return
		For Local value:TCompilerIrEnumValue = EachIn irEnum.values
			value.nameStringLiteralId = RegisterStringValue(value.name, value.source).literalId
			value.ordinalStringLiteralId = RegisterStringValue(String(value.integerValue), value.source).literalId
		Next
	End Method

	Function EnumRuntimeTypeTag:String(underlyingType:String)
		Select underlyingType.ToLower()
			Case "byte" Return "b"
			Case "short" Return "s"
			Case "int" Return "i"
			Case "uint" Return "u"
			Case "long" Return "l"
			Case "ulong" Return "y"
			Case "size_t" Return "t"
			Case "longint" Return "v"
			Case "ulongint" Return "e"
		End Select
		Return ""
	End Function

	Method AddInterfaceShell:TCompilerIrInterface(symbol:TSymbol)
		If Not symbol Then Return Null
		Local known:TCompilerIrInterface = TCompilerIrInterface(interfacesBySymbol.ValueForKey(symbol))
		If known Then Return known
		Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(symbol.declaration)
		Local isGeneric:Int = symbol.genericArity <> 0
		If Not symbol.isImported And declaration And declaration.header Then isGeneric = declaration.header.genericParameters.length > 0
		If isGeneric Then
			If GenericInterfaceTemplatePlanned(symbol) Then Return Null
			AddUnsupported("BMXC1160", TBccMessages.IrLoweringGenericInterfaceRequiresCanonicalSpecialization(), declaration)
			Return Null
		End If
		If Not symbol.isImported And (Not declaration Or Not declaration.header) Then Return Null
		If symbol.isImported And symbol.externalName.length Then
			Local existing:TCompilerIrInterface = TCompilerIrInterface(interfacesByAbiName.ValueForKey(symbol.externalName.ToLower()))
			If existing Then
				interfacesBySymbol.Insert(symbol, existing)
				Return existing
			End If
		End If
		Local irInterface:TCompilerIrInterface = New TCompilerIrInterface
		irInterface.interfaceId = "if" + nextInterfaceId
		nextInterfaceId :+ 1
		irInterface.name = symbol.name
		irInterface.semanticType = TypeName(symbol.declaredType)
		irInterface.visibility = symbol.visibility
		irInterface.isImported = symbol.isImported
		irInterface.isExternInterface = symbol.isExternal
		irInterface.abiName = symbol.externalName
		If irInterface.isExternInterface And Not irInterface.abiName.length Then irInterface.abiName = symbol.name
		If Not irInterface.isExternInterface And Not irInterface.isImported And analysis.model.moduleName.length And symbol.visibility = VISIBILITY_PUBLIC Then irInterface.abiName = TCompilerAbiNamer.ClassName(analysis.model, symbol, irInterface.interfaceId)
		If Not irInterface.isImported And Not irInterface.abiName.length And directMethodLayoutSymbols.Contains(symbol) Then irInterface.abiName = TCompilerDirectMethodAbi.OwnerAbiName(analysis.model, symbol)
		If irInterface.abiName.length And Not irInterface.isExternInterface Then irInterface.methodsAbiName = irInterface.abiName + "_methods"
		If irInterface.isImported And irInterface.methodsAbiName.length Then irInterface.methodsLayoutOwnedExternally = True
		If irInterface.isImported And irInterface.isExternInterface Then irInterface.methodsLayoutOwnedExternally = True
		irInterface.originModule = symbol.originModule
		irInterface.source = SourceForSymbol(symbol)
		irInterface.metadata = MetadataOf(symbol)
		interfacesBySymbol.Insert(symbol, irInterface)
		If irInterface.abiName.length Then interfacesByAbiName.Insert(irInterface.abiName.ToLower(), irInterface)
		interfaceSymbols :+ [symbol]
		result.interfaces :+ [irInterface]
		If symbol.isImported And Not irInterface.abiName.length Then AddUnsupported("BMXC1166", TBccMessages.IrLoweringImportedInterfaceAbiNameMissing(symbol.QualifiedName()), symbol.declaration)
		If symbol.isImported And irInterface.abiName.length And TCompilerAbiNamer.Sanitize(irInterface.abiName) <> irInterface.abiName Then AddUnsupported("BMXC1167", TBccMessages.IrLoweringImportedInterfaceAbiNameRequiresLinkerRepresentation(irInterface.abiName), symbol.declaration)
		Return irInterface
	End Method

	Method GenericInterfaceTemplatePlanned:Int(symbol:TSymbol)
		If Not symbol Or Not genericPlan Then Return False
		If genericPlan.specializedSourceSymbols.Contains(symbol) Then Return True
		For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
			If Not unit Or Not unit.ir Or Not unit.ir.isInterface Then Continue
			If unit.specialization.artifact.identity.qualifiedName.ToLower() = symbol.QualifiedName().ToLower() Then Return True
			If unit.specialization.artifact.identity.qualifiedName.ToLower() = symbol.name.ToLower() Then Return True
		Next
		Return False
	End Method

	Method EnsureInterfaceShell:TCompilerIrInterface(symbol:TSymbol)
		Local existing:TCompilerIrInterface = TCompilerIrInterface(interfacesBySymbol.ValueForKey(symbol))
		If existing Then Return existing
		Local irInterface:TCompilerIrInterface = AddInterfaceShell(symbol)
		If irInterface Then CompleteInterfaceLayout(symbol)
		Return irInterface
	End Method

	Method CompleteInterfaceLayout(symbol:TSymbol)
		If Not symbol Or completedInterfaceLayouts.Contains(symbol) Then Return
		Local irInterface:TCompilerIrInterface = TCompilerIrInterface(interfacesBySymbol.ValueForKey(symbol))
		If Not irInterface Then Return
		Local methodMap:TMap = New TMap
		interfaceMethodsByInterface.Insert(irInterface, methodMap)
		Local info:TTypeInheritanceInfo = analysis.model.InheritanceInfo(symbol)
		If info Then
			' Compact snapshots encode the first Interface parent after "^" and
			' any additional parents after "@". Source declarations retain all
			' Extends parents as base edges, so flatten both groups here.
			Local interfaceEdges:TInheritanceEdge[] = info.baseEdges + info.interfaceEdges
			For Local edge:TInheritanceEdge = EachIn interfaceEdges
				If IsInterfaceRootType(edge.semanticType) Then Continue
				Local namedBase:TNamedSemanticType = TNamedSemanticType(edge.semanticType)
				Local baseInterface:TCompilerIrInterface
				If namedBase And namedBase.symbol Then baseInterface = EnsureInterfaceShell(namedBase.symbol)
				If Not baseInterface Then
					AddUnsupported("BMXC1161", TBccMessages.IrLoweringInterfaceInheritanceRequiresPublishedAbi(), edge.syntax)
					Continue
				End If
				CompleteInterfaceLayout(namedBase.symbol)
				irInterface.baseInterfaceIds :+ [baseInterface.interfaceId]
				For Local baseMethod:TCompilerIrInterfaceMethod = EachIn baseInterface.methods
					Local requirement:TSymbol = TSymbol(interfaceMethodSymbols.ValueForKey(baseMethod))
					If Not requirement Or methodMap.Contains(requirement) Then Continue
					Local inheritedMethod:TCompilerIrInterfaceMethod = CopyInterfaceMethod(baseMethod, "im" + irInterface.methods.length)
					methodMap.Insert(requirement, inheritedMethod)
					interfaceMethodSymbols.Insert(inheritedMethod, requirement)
					irInterface.methods :+ [inheritedMethod]
				Next
			Next
		End If
		If symbol.memberScope Then
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If Not member Or member.kind <> SYMBOL_ROUTINE Then Continue
				If member.genericArity Then
					' Closed generic Interface methods are application-owned typed
					' dispatch units. They deliberately consume no fixed Interface slot.
					Continue
				End If
				If Not IsSupportedReturnType(member.declaredType) Then
					AddUnsupported("BMXC1163", TBccMessages.IrLoweringInterfaceMethodReturnTypeOutsideAbiSlice(TypeName(member.declaredType)), member.declaration)
					Continue
				End If
				Local interfaceMethod:TCompilerIrInterfaceMethod = New TCompilerIrInterfaceMethod
				interfaceMethod.slotId = "im" + irInterface.methods.length
				interfaceMethod.name = member.name
				interfaceMethod.declaringInterfaceId = irInterface.interfaceId
				interfaceMethod.abiName = member.externalName
				If Not irInterface.isExternInterface And Not member.isImported And irInterface.abiName.length Then interfaceMethod.abiName = TCompilerAbiNamer.RoutineName(analysis.model, member, interfaceMethod.slotId)
				interfaceMethod.slotAbiName = PublishedInterfaceSlotName(irInterface, interfaceMethod)
				interfaceMethod.returnType = TypeName(member.declaredType)
				interfaceMethod.implementationKind = member.interfaceMethodKind
				If member.isImported And member.interfaceMethodKind = INTERFACE_METHOD_DEFAULT Then interfaceMethod.defaultImplementationAbiName = member.externalName
				Local interfaceDeclaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(member.declaration)
				Local callableReturn:TCallableSemanticType = TCallableSemanticType(member.declaredType)
				If callableReturn Then
					interfaceMethod.callableReturnType = TypeName(callableReturn.returnType)
					interfaceMethod.callableReturnParameters = CallableParameters(callableReturn)
					interfaceMethod.callableReturnCallingConvention = callableReturn.callingConvention
					If interfaceDeclaration And interfaceDeclaration.signature And interfaceDeclaration.signature.callableReturnType Then ApplyCallableParameterNames(interfaceMethod.callableReturnParameters, interfaceDeclaration.signature.callableReturnType)
				End If
				interfaceMethod.callingConvention = member.callingConvention
				interfaceMethod.source = SourceForSymbol(member)
				interfaceMethod.metadata = MetadataOf(member)
				interfaceMethod.parameters = New TCompilerIrParameter[member.parameters.length]
				Local supportedParameters:Int = True
				For Local index:Int = 0 Until member.parameters.length
					Local sourceParameter:TSemanticParameter = member.parameters[index]
					If Not sourceParameter Or Not IsSupportedAbiParameterType(sourceParameter.semanticType) Or Not IsSupportedParameterMode(sourceParameter) Then
						AddUnsupported("BMXC1163", TBccMessages.IrLoweringInterfaceMethodParametersRequireSupportedAbiTypes(), member.declaration)
						supportedParameters = False
						Exit
					End If
					Local parameter:TCompilerIrParameter = New TCompilerIrParameter
					parameter.symbolId = "ip" + index
					If sourceParameter.symbol Then parameter.name = sourceParameter.symbol.name Else parameter.name = "arg" + index
					parameter.semanticType = TypeName(sourceParameter.semanticType)
					parameter.passingMode = sourceParameter.passingMode
					PopulateParameterShape(parameter, sourceParameter.semanticType)
					If interfaceDeclaration And interfaceDeclaration.signature And index < interfaceDeclaration.signature.parameters.length Then ApplyCallableParameterNames(parameter.callableParameters, interfaceDeclaration.signature.parameters[index].callableType)
					interfaceMethod.parameters[index] = parameter
				Next
				If Not supportedParameters Then Continue
				methodMap.Insert(member, interfaceMethod)
				interfaceMethodSymbols.Insert(interfaceMethod, member)
				irInterface.methods :+ [interfaceMethod]
			Next
		End If
		completedInterfaceLayouts.Insert(symbol, symbol)
	End Method

	Method CopyInterfaceMethod:TCompilerIrInterfaceMethod(sourceMethod:TCompilerIrInterfaceMethod, slotId:String)
		Local copied:TCompilerIrInterfaceMethod = New TCompilerIrInterfaceMethod
		copied.slotId = slotId
		copied.slotAbiName = sourceMethod.slotAbiName
		copied.name = sourceMethod.name
		copied.declaringInterfaceId = sourceMethod.declaringInterfaceId
		copied.abiName = sourceMethod.abiName
		copied.returnType = sourceMethod.returnType
		copied.callableReturnType = sourceMethod.callableReturnType
		copied.callableReturnParameters = sourceMethod.callableReturnParameters
		copied.callableReturnCallingConvention = sourceMethod.callableReturnCallingConvention
		copied.callingConvention = sourceMethod.callingConvention
		copied.parameters = sourceMethod.parameters
		copied.implementationKind = sourceMethod.implementationKind
		copied.defaultFunctionId = sourceMethod.defaultFunctionId
		copied.defaultImplementationAbiName = sourceMethod.defaultImplementationAbiName
		copied.source = sourceMethod.source
		copied.metadata = sourceMethod.metadata
		Return copied
	End Method

	Method PublishedInterfaceSlotName:String(irInterface:TCompilerIrInterface, interfaceMethod:TCompilerIrInterfaceMethod)
		If irInterface And irInterface.isExternInterface And interfaceMethod Then
			If interfaceMethod.abiName.length Then Return interfaceMethod.abiName
			Return interfaceMethod.name
		End If
		If Not irInterface Or Not interfaceMethod Or Not irInterface.abiName.length Or Not interfaceMethod.abiName.length Then Return ""
		Local prefix:String = irInterface.abiName + "_"
		If interfaceMethod.abiName.length <= prefix.length Or interfaceMethod.abiName[..prefix.length] <> prefix Then Return ""
		Return "m_" + interfaceMethod.abiName[prefix.length..]
	End Method

	Function ObjectSlotKind:Int(symbol:TSymbol)
		If Not symbol Then Return IR_OBJECT_SLOT_NONE
		For Local parameter:TSemanticParameter = EachIn symbol.parameters
			If parameter.passingMode <> PARAMETER_PASS_VALUE Then Return IR_OBJECT_SLOT_NONE
		Next
		Local returnType:String = TypeName(symbol.declaredType).ToLower()
		Select symbol.name.ToLower()
			Case "tostring"
				If symbol.parameters.length = 0 And returnType = "string" Then Return IR_OBJECT_SLOT_TO_STRING
			Case "compare"
				If symbol.parameters.length = 1 And returnType = "int" And TypeName(symbol.parameters[0].semanticType).ToLower() = "object" Then Return IR_OBJECT_SLOT_COMPARE
			Case "sendmessage"
				If symbol.parameters.length = 2 And returnType = "object" And TypeName(symbol.parameters[0].semanticType).ToLower() = "object" And TypeName(symbol.parameters[1].semanticType).ToLower() = "object" Then Return IR_OBJECT_SLOT_SEND_MESSAGE
			Case "hashcode"
				If symbol.parameters.length = 0 And returnType = "uint" Then Return IR_OBJECT_SLOT_HASH_CODE
			Case "equals"
				If symbol.parameters.length = 1 And returnType = "int" And TypeName(symbol.parameters[0].semanticType).ToLower() = "object" Then Return IR_OBJECT_SLOT_EQUALS
		End Select
		Return IR_OBJECT_SLOT_NONE
	End Function

	Function CloneClassSlot:TCompilerIrClassFunctionSlot(source:TCompilerIrClassFunctionSlot)
		Local slot:TCompilerIrClassFunctionSlot = New TCompilerIrClassFunctionSlot
		slot.slotId = source.slotId
		slot.dispatchKey = source.dispatchKey
		slot.declaringClassId = source.declaringClassId
		slot.declaringImportedClassId = source.declaringImportedClassId
		slot.receiverClassId = source.receiverClassId
		slot.receiverImportedClassId = source.receiverImportedClassId
		slot.functionId = source.functionId
		slot.name = source.name
		slot.abiName = source.abiName
		slot.slotName = source.slotName
		slot.returnType = source.returnType
		slot.callableReturnType = source.callableReturnType
		slot.callableReturnParameters = source.callableReturnParameters
		slot.callableReturnCallingConvention = source.callableReturnCallingConvention
		slot.callingConvention = source.callingConvention
		slot.parameters = source.parameters
		slot.isMethod = source.isMethod
		slot.isAbstract = source.isAbstract
		slot.source = source.source
		slot.metadata = source.metadata
		Return slot
	End Function

	Method ClassById:TCompilerIrClass(classId:String)
		For Local irClass:TCompilerIrClass = EachIn result.classes
			If irClass.classId = classId Then Return irClass
		Next
		Return Null
	End Method

	Method GenericIrSemanticTypeMatches:Int(genericTypeName:String, semanticType:TSemanticType)
		If genericTypeName.ToLower() = TypeName(semanticType).ToLower() Then Return True
		Local arrayType:TArraySemanticType = TArraySemanticType(semanticType)
		If arrayType Then
			' Closed generic ABI types preserve local nominal elements by their
			' runtime identity (for example @runtime-class:...[]), while the
			' selected source constructor retains the semantic array type. Compare
			' the element recursively so Type, Interface, Struct, Enum and nested
			' generic elements select the constructor published by the specialization.
			Local arraySuffix:String = "["
			For Local rankIndex:Int = 1 Until arrayType.rank
				arraySuffix :+ ","
			Next
			arraySuffix :+ "]"
			Local normalizedGenericName:String = genericTypeName.ToLower()
			If normalizedGenericName.EndsWith(arraySuffix) Then
				Return GenericIrSemanticTypeMatches(normalizedGenericName[..normalizedGenericName.length - arraySuffix.length], arrayType.elementType)
			End If
			Local canonicalElement:String = CanonicalSemanticTypeName(arrayType.elementType)
			Return genericTypeName.ToLower() = canonicalElement + "[" + arrayType.rank + "]"
		End If
		Local pointerType:TPointerSemanticType = TPointerSemanticType(semanticType)
		If pointerType Then Return genericTypeName.ToLower() = CanonicalSemanticTypeName(pointerType.elementType) + " ptr"
		Local fixedArray:TStaticArraySemanticType = TStaticArraySemanticType(semanticType)
		If fixedArray Then Return genericTypeName.ToLower() = "staticarray " + CanonicalSemanticTypeName(fixedArray.elementType) + "[" + fixedArray.length + "]"
		Local irClass:TCompilerIrClass = ClassForType(semanticType)
		If irClass And genericTypeName.ToLower() = "@runtime-class:" + irClass.abiName.ToLower() Then Return True
		Local importedClass:TCompilerIrImportedClass = ImportedClassForType(semanticType)
		If importedClass And genericTypeName.ToLower() = "@runtime-class:" + importedClass.abiName.ToLower() Then Return True
		Local irInterface:TCompilerIrInterface = InterfaceForType(semanticType)
		If irInterface And genericTypeName.ToLower() = "@runtime-interface:" + irInterface.abiName.ToLower() Then Return True
		Local irStruct:TCompilerIrStruct = StructForType(semanticType)
		If irStruct And genericTypeName.ToLower() = "@runtime-struct:" + irStruct.abiName.ToLower() Then Return True
		Local importedStruct:TCompilerIrImportedStruct = ImportedStructForType(semanticType)
		If importedStruct And genericTypeName.ToLower() = "@runtime-struct:" + importedStruct.abiName.ToLower() Then Return True
		Local irEnum:TCompilerIrEnum = EnumForType(semanticType)
		If irEnum And genericTypeName.ToLower() = "@runtime-enum:" + irEnum.abiName.ToLower() Then Return True
		Return genericTypeName.ToLower() = CanonicalSemanticTypeName(semanticType)
	End Method

	Method ImportedField:TCompilerIrImportedField(symbol:TSymbol, useSyntax:TSyntaxNode)
		If Not IsImportedFieldSymbol(symbol) Then Return Null
		Local known:TCompilerIrImportedField = TCompilerIrImportedField(importedFieldsBySymbol.ValueForKey(symbol))
		If known Then Return known
		Local staticArrayType:TStaticArraySemanticType = TStaticArraySemanticType(symbol.declaredType)
		If Not IsSupportedAbiParameterType(symbol.declaredType) And Not IsSupportedStaticArrayType(staticArrayType) Then
			AddUnsupported("BMXC1182", TBccMessages.IrLoweringImportedFieldTypeOutsideValueAbi(TypeName(symbol.declaredType)), useSyntax)
			Return Null
		End If
		Local owner:TSymbol = symbol.containingScope.owner
		Local importedClass:TCompilerIrImportedClass = EnsureImportedClass(owner)
		If Not importedClass Then Return Null
		Local fieldRecord:TCompilerIrImportedField = New TCompilerIrImportedField
		fieldRecord.fieldId = "icf" + nextImportedFieldId
		nextImportedFieldId :+ 1
		fieldRecord.declaringImportedClassId = importedClass.importedClassId
		fieldRecord.name = symbol.name
		fieldRecord.abiName = TCompilerAbiNamer.Sanitize("_" + owner.externalName.ToLower() + "_" + symbol.name.ToLower())
		fieldRecord.semanticType = TypeName(symbol.declaredType)
		If staticArrayType Then
			fieldRecord.isStaticArray = True
			fieldRecord.staticArrayElementType = TypeName(staticArrayType.elementType)
			fieldRecord.staticArrayLength = staticArrayType.length
			Local staticElementStruct:TCompilerIrStruct = StructForType(staticArrayType.elementType)
			Local staticElementImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(staticArrayType.elementType)
			If staticElementStruct Then fieldRecord.staticArrayStructId = staticElementStruct.structId
			If staticElementImportedStruct Then fieldRecord.staticArrayImportedStructId = staticElementImportedStruct.importedStructId
			If IsManagedReferenceType(staticArrayType.elementType) Then importedClass.hasManagedFields = True
			If staticElementStruct And staticElementStruct.containsManagedReferences Then importedClass.hasManagedFields = True
			If staticElementImportedStruct And staticElementImportedStruct.containsManagedReferences Then importedClass.hasManagedFields = True
		End If
		Local callableType:TCallableSemanticType = TCallableSemanticType(symbol.declaredType)
		If callableType Then
			fieldRecord.callableReturnType = TypeName(callableType.returnType)
			fieldRecord.callableParameters = CallableParameters(callableType)
			fieldRecord.callableCallingConvention = callableType.callingConvention
		End If
		fieldRecord.visibility = symbol.visibility
		fieldRecord.isReadOnly = symbol.isReadOnly
		fieldRecord.source = SourceForSymbol(symbol)
		If symbol.originPath.length Then fieldRecord.source.path = symbol.originPath
		fieldRecord.metadata = MetadataOf(symbol)
		importedFieldsBySymbol.Insert(symbol, fieldRecord)
		importedClass.fields :+ [fieldRecord]
		Return fieldRecord
	End Method

	Function IsImportedFieldSymbol:Int(symbol:TSymbol)
		Return symbol And symbol.kind = SYMBOL_FIELD And symbol.isImported And symbol.containingScope And symbol.containingScope.owner And symbol.containingScope.owner.kind = SYMBOL_TYPE And symbol.containingScope.owner.isImported
	End Function

	Method ExternalFunction:TCompilerIrExternalFunction(symbol:TSymbol, callSyntax:TSyntaxNode)
		If Not symbol Or (Not symbol.isImported And Not symbol.isExternal) Or symbol.kind <> SYMBOL_ROUTINE Then Return Null
		If symbol.genericArity <> 0 Then Return Null
		If symbol.interfaceRecord And symbol.interfaceRecord.kind <> INTERFACE_RECORD_FUNCTION And symbol.interfaceRecord.kind <> INTERFACE_RECORD_TYPE_FUNCTION Then Return Null
		Local sourceDeclaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(symbol.declaration)
		If sourceDeclaration And sourceDeclaration.isMethod Then Return Null
		If symbol.isExternal And Not symbol.isImported And TClosureSemanticType(symbol.declaredType) Then
			AddUnsupported("BMXC1244", TBccMessages.IrLoweringClosureNativeAbiRepresentationMissing(), callSyntax)
			Return Null
		End If
		If symbol.isExternal And Not symbol.isImported Then
			For Local parameter:TSemanticParameter = EachIn symbol.parameters
				If parameter And TClosureSemanticType(parameter.semanticType) Then
					AddUnsupported("BMXC1244", TBccMessages.IrLoweringClosureNativeAbiRepresentationMissing(), callSyntax)
					Return Null
				End If
			Next
		End If
		If TCallableSemanticType(symbol.declaredType) And symbol.containingScope And symbol.containingScope.owner Then
			Local owner:TSymbol = symbol.containingScope.owner
			If owner.kind <> SYMBOL_TYPE Or Not symbol.interfaceRecord Or symbol.interfaceRecord.kind <> INTERFACE_RECORD_TYPE_FUNCTION Then
				AddUnsupported("BMXC1112", TBccMessages.IrLoweringImportedMemberCallableReturnSlotUnsupported(), callSyntax)
				Return Null
			End If
		End If
		If Not symbol.externalName.length Then
			AddUnsupported("BMXC1111", TBccMessages.IrLoweringImportedRoutineAbiNameMissing(symbol.QualifiedName()), callSyntax)
			Return Null
		End If
		Local linkerName:String = ExternalRoutineLinkerName(symbol.externalName)
		If Not linkerName.length Then
			AddUnsupported("BMXC1115", TBccMessages.IrLoweringImportedNativeAbiNameRequiresLinkerRepresentation(symbol.externalName), callSyntax)
			Return Null
		End If
		If Not IsSupportedReturnType(symbol.declaredType) Then
			AddUnsupported("BMXC1112", TBccMessages.IrLoweringImportedRoutineReturnOutsideScalarAbi(TypeName(symbol.declaredType)), callSyntax)
			Return Null
		End If
		For Local parameter:TSemanticParameter = EachIn symbol.parameters
			If Not parameter Or Not IsSupportedAbiParameterType(parameter.semanticType) Then
				Local parameterType:String = "?"
				If parameter Then parameterType = TypeName(parameter.semanticType)
				AddUnsupported("BMXC1112", TBccMessages.IrLoweringImportedRoutineParameterOutsideOrdinaryCAbi(symbol.QualifiedName(), parameterType), callSyntax)
				Return Null
			End If
			If Not IsSupportedParameterMode(parameter) Then
				AddUnsupported("BMXC1112", TBccMessages.IrLoweringImportedRoutineVarParameterTypeUnsupported(), callSyntax)
				Return Null
			End If
		Next
		Local existing:TCompilerIrExternalFunction = TCompilerIrExternalFunction(externalFunctionsBySymbol.ValueForKey(symbol))
		If existing Then Return existing
		Local externalFunction:TCompilerIrExternalFunction = New TCompilerIrExternalFunction
		externalFunction.functionId = "ext" + nextExternalFunctionId
		nextExternalFunctionId :+ 1
		externalFunction.sourceName = symbol.name
		externalFunction.callingConvention = symbol.callingConvention
		externalFunction.abiName = linkerName
		externalFunction.nativeDeclaration = ExternalRoutineNativeDeclaration(symbol.externalName)
		externalFunction.nativeReturnType = ExternalRoutineNativeReturnType(symbol.externalName)
		externalFunction.nativeParameterTypes = ExternalRoutineNativeParameterTypes(symbol.externalName)
		externalFunction.nativeDeclarationSuppressesPrototype = symbol.externalName.Trim().EndsWith("!")
		externalFunction.suppressNativePrototype = externalFunction.nativeDeclarationSuppressesPrototype Or IsStandardNativeFunction(linkerName)
		externalFunction.originModule = symbol.originModule
		externalFunction.isImportedModuleRoutine = symbol.isImported And symbol.originModule.length > 0
		externalFunction.isPublished = Not symbol.isImported And symbol.visibility = VISIBILITY_PUBLIC And analysis And analysis.model And analysis.model.moduleName.length > 0
		externalFunction.returnType = TypeName(symbol.declaredType)
		externalFunction.nativeStringReturnEncoding = symbol.nativeStringReturnEncoding
		Local callableReturn:TCallableSemanticType = TCallableSemanticType(symbol.declaredType)
		If callableReturn Then
			externalFunction.callableReturnType = TypeName(callableReturn.returnType)
			externalFunction.callableReturnParameters = CallableParameters(callableReturn)
			externalFunction.callableReturnCallingConvention = callableReturn.callingConvention
		End If
		externalFunction.source = SourceForSymbol(symbol)
		externalFunction.parameters = New TCompilerIrParameter[symbol.parameters.length]
		For Local index:Int = 0 Until symbol.parameters.length
			Local sourceParameter:TSemanticParameter = symbol.parameters[index]
			Local parameter:TCompilerIrParameter = New TCompilerIrParameter
			parameter.symbolId = "ep" + index
			If sourceParameter.symbol Then parameter.name = sourceParameter.symbol.name Else parameter.name = "arg" + index
			parameter.semanticType = TypeName(sourceParameter.semanticType)
			parameter.passingMode = sourceParameter.passingMode
			parameter.nativeStringEncoding = sourceParameter.nativeStringEncoding
			parameter.isOptional = sourceParameter.optional
			PopulateParameterDefault(parameter, sourceParameter)
			PopulateParameterShape(parameter, sourceParameter.semanticType)
			externalFunction.parameters[index] = parameter
		Next
		externalFunctionsBySymbol.Insert(symbol, externalFunction)
		result.externalFunctions :+ [externalFunction]
		Return externalFunction
	End Method

	' Legacy native declarations may carry a complete C prototype as their
	' external-name string. Validate and split that declaration at ingestion so
	' semantic identity remains the linker identifier while the C backend can
	' preserve typedef-rich ABI spellings such as BBClass* and BBArray*.
	Function ExternalRoutineLinkerName:String(externalName:String)
		Return TCompilerNativeDeclaration.LinkerName(externalName)
	End Function

	Function ExternalRoutineNativeDeclaration:String(externalName:String)
		Return TCompilerNativeDeclaration.Declaration(externalName)
	End Function

	Function ExternalRoutineNativeReturnType:String(externalName:String)
		Return TCompilerNativeDeclaration.ReturnType(externalName)
	End Function

	Function ExternalRoutineNativeParameterTypes:String[](externalName:String)
		Return TCompilerNativeDeclaration.ParameterTypes(externalName)
	End Function

	Function ExternalRoutineNativeCallableCast:String(externalName:String)
		Local linkerName:String = ExternalRoutineLinkerName(externalName)
		If Not linkerName.length Then Return ""
		Local declaration:String = externalName.Trim()
		If declaration.EndsWith("!") Then declaration = declaration[..declaration.length - 1].Trim()
		Local openParen:Int = declaration.Find("(")
		Local closeParen:Int = declaration.FindLast(")")
		If openParen <= 0 Or closeParen <= openParen Then Return ""
		Local linkerStart:Int = declaration[..openParen].FindLast(linkerName)
		If linkerStart <= 0 Then Return ""
		Local returnType:String = declaration[..linkerStart].Trim()
		If Not returnType.length Then Return ""
		Return returnType + " (*)" + declaration[openParen..closeParen + 1]
	End Function

	Function IsStandardNativeFunction:Int(linkerName:String)
		Local lower:String = linkerName.ToLower()
		Local standardNames:String = ";isalnum;isalpha;isascii;isblank;iscntrl;isdigit;isgraph;islower;isprint;ispunct;isspace;isupper;isxdigit;strlen;_wgetenv;_wputenv;"
		Return standardNames.Find(";" + lower + ";") >= 0
	End Function

	Method ImportedDirectMethod:TCompilerIrExternalFunction(symbol:TSymbol, receiverType:TSemanticType, callSyntax:TSyntaxNode, useDeclaringReceiver:Int = False)
		If Not symbol Or Not symbol.isImported Or symbol.kind <> SYMBOL_ROUTINE Or Not symbol.interfaceRecord Or symbol.interfaceRecord.kind <> INTERFACE_RECORD_METHOD Then Return Null
		Local existing:TCompilerIrExternalFunction = TCompilerIrExternalFunction(externalFunctionsBySymbol.ValueForKey(symbol))
		If existing Then Return existing
		' A direct Super call invokes the declaring implementation, even when
		' the expression receiver is an intermediate or concrete derived Type.
		' Its C prototype therefore belongs to the method's declaring owner.
		' Using the expression type here gives the same ABI symbol a different
		' receiver prototype in every consuming source header.
		Local abiReceiverType:TSemanticType = receiverType
		Local declaringOwner:TSymbol
		If useDeclaringReceiver Then
			If symbol.containingScope Then declaringOwner = symbol.containingScope.owner
			If declaringOwner And declaringOwner.declaredType Then abiReceiverType = declaringOwner.declaredType
		End If
		If symbol.genericArity Or Not symbol.externalName.length Or TCompilerAbiNamer.Sanitize(symbol.externalName) <> symbol.externalName Then
			AddUnsupported("BMXC1172", TBccMessages.IrLoweringDirectImportedMethodAbiIdentityMissing(symbol.QualifiedName()), callSyntax)
			Return Null
		End If
		If Not IsSupportedValueType(abiReceiverType) Or Not IsSupportedReturnType(symbol.declaredType) Then
			AddUnsupported("BMXC1175", TBccMessages.IrLoweringDirectImportedMethodTypeUnsupported(symbol.QualifiedName()), callSyntax)
			Return Null
		End If
		For Local parameter:TSemanticParameter = EachIn symbol.parameters
			If Not parameter Or Not IsSupportedAbiParameterType(parameter.semanticType) Or Not IsSupportedParameterMode(parameter) Then
				AddUnsupported("BMXC1175", TBccMessages.IrLoweringDirectImportedMethodParameterTypeUnsupported(), callSyntax)
				Return Null
			End If
		Next
		Local externalFunction:TCompilerIrExternalFunction = New TCompilerIrExternalFunction
		externalFunction.functionId = "ext" + nextExternalFunctionId
		nextExternalFunctionId :+ 1
		externalFunction.sourceName = symbol.name
		externalFunction.abiName = symbol.externalName
		externalFunction.implementationAbiName = externalFunction.abiName
		If useDeclaringReceiver And declaringOwner And declaringOwner.externalName <> "bbObjectClass" And Not externalFunction.implementationAbiName.StartsWith("_") Then
			externalFunction.implementationAbiName = "_" + externalFunction.implementationAbiName
		End If
		externalFunction.originModule = symbol.originModule
		externalFunction.isImportedModuleRoutine = symbol.isImported And symbol.originModule.length > 0
		externalFunction.returnType = TypeName(symbol.declaredType)
		externalFunction.isDirectMethod = True
		externalFunction.source = SourceForSymbol(symbol)
		externalFunction.parameters = New TCompilerIrParameter[symbol.parameters.length + 1]
		Local receiverParameter:TCompilerIrParameter = New TCompilerIrParameter
		receiverParameter.symbolId = externalFunction.functionId + "_receiver"
		receiverParameter.name = "self"
		receiverParameter.semanticType = TypeName(abiReceiverType)
		externalFunction.parameters[0] = receiverParameter
		For Local index:Int = 0 Until symbol.parameters.length
			Local sourceParameter:TSemanticParameter = symbol.parameters[index]
			Local parameter:TCompilerIrParameter = New TCompilerIrParameter
			parameter.symbolId = "ep" + index
			If sourceParameter.symbol Then parameter.name = sourceParameter.symbol.name Else parameter.name = "arg" + index
			parameter.semanticType = TypeName(sourceParameter.semanticType)
			parameter.passingMode = sourceParameter.passingMode
			PopulateParameterShape(parameter, sourceParameter.semanticType)
			externalFunction.parameters[index + 1] = parameter
		Next
		externalFunctionsBySymbol.Insert(symbol, externalFunction)
		result.externalFunctions :+ [externalFunction]
		Return externalFunction
	End Method

	Method ImportedMethod:TCompilerIrImportedMethod(symbol:TSymbol, callSyntax:TSyntaxNode)
		If Not symbol Or Not symbol.isImported Or symbol.kind <> SYMBOL_ROUTINE Then Return Null
		If Not symbol.interfaceRecord Or symbol.interfaceRecord.kind <> INTERFACE_RECORD_METHOD Then Return Null
		Local known:TCompilerIrImportedMethod = TCompilerIrImportedMethod(importedMethodsBySymbol.ValueForKey(symbol))
		If known Then Return known
		Local owner:TSymbol
		If symbol.containingScope Then owner = symbol.containingScope.owner
		Local importedClass:TCompilerIrImportedClass = EnsureImportedClass(owner)
		If Not importedClass Then Return Null
		If symbol.genericArity <> 0 Then
			AddUnsupported("BMXC1174", TBccMessages.IrLoweringGenericImportedMethodRequiresSpecialization(symbol.QualifiedName()), callSyntax)
			Return Null
		End If
		If Not IsSupportedReturnType(symbol.declaredType) Then
			AddUnsupported("BMXC1175", TBccMessages.IrLoweringImportedMethodReturnTypeUnsupported(TypeName(symbol.declaredType)), callSyntax)
			Return Null
		End If
		For Local parameter:TSemanticParameter = EachIn symbol.parameters
			If Not parameter Or Not IsSupportedAbiParameterType(parameter.semanticType) Or Not IsSupportedParameterMode(parameter) Then
				AddUnsupported("BMXC1175", TBccMessages.IrLoweringImportedMethodParameterTypeUnsupported(), callSyntax)
				Return Null
			End If
		Next
		Local slotName:String = ImportedMethodSlotName(symbol, owner)
		If Not slotName.length Then
			Local objectSlotKind:Int = ObjectSlotKind(symbol)
			If objectSlotKind <> IR_OBJECT_SLOT_NONE Then
				slotName = symbol.name
			Else If symbol.name.ToLower() = "delete" And owner.externalName = "bbObjectClass" Then
				slotName = "dtor"
			End If
		End If
		If Not slotName.length Then
			AddUnsupported("BMXC1172", TBccMessages.IrLoweringImportedMethodClassSlotAbiNameMissing(symbol.QualifiedName(), symbol.externalName), callSyntax)
			Return Null
		End If
		Local importedMethod:TCompilerIrImportedMethod = New TCompilerIrImportedMethod
		importedMethod.methodId = "icm" + nextImportedMethodId
		nextImportedMethodId :+ 1
		importedMethod.declaringImportedClassId = importedClass.importedClassId
		importedMethod.name = symbol.name
		importedMethod.abiName = symbol.externalName
		importedMethod.implementationAbiName = importedMethod.abiName
		If importedClass.abiName <> "bbObjectClass" And Not importedMethod.implementationAbiName.StartsWith("_") Then importedMethod.implementationAbiName = "_" + importedMethod.implementationAbiName
		importedMethod.slotName = slotName
		importedMethod.returnType = TypeName(symbol.declaredType)
		Local callableReturn:TCallableSemanticType = TCallableSemanticType(symbol.declaredType)
		If callableReturn Then
			importedMethod.callableReturnType = TypeName(callableReturn.returnType)
			importedMethod.callableReturnParameters = CallableParameters(callableReturn)
			importedMethod.callableReturnCallingConvention = callableReturn.callingConvention
		End If
		importedMethod.callingConvention = symbol.callingConvention
		importedMethod.isAbstract = symbol.isAbstract
		importedMethod.source = SourceForSymbol(symbol)
		importedMethod.metadata = MetadataOf(symbol)
		importedMethod.parameters = New TCompilerIrParameter[symbol.parameters.length]
		For Local index:Int = 0 Until symbol.parameters.length
			Local sourceParameter:TSemanticParameter = symbol.parameters[index]
			Local irParameter:TCompilerIrParameter = New TCompilerIrParameter
			irParameter.symbolId = "imp" + index
			If sourceParameter.symbol Then irParameter.name = sourceParameter.symbol.name Else irParameter.name = "arg" + index
			irParameter.semanticType = TypeName(sourceParameter.semanticType)
			irParameter.passingMode = sourceParameter.passingMode
			PopulateParameterShape(irParameter, sourceParameter.semanticType)
			importedMethod.parameters[index] = irParameter
		Next
		importedMethodsBySymbol.Insert(symbol, importedMethod)
		importedClass.methods :+ [importedMethod]
		Return importedMethod
	End Method

	Method GenericImportedMethod:TCompilerIrImportedMethod(importedClass:TCompilerIrImportedClass, symbol:TSymbol)
		If Not importedClass Or Not symbol Then Return Null
		Local arityMatch:TCompilerIrImportedMethod
		Local arityMatchCount:Int
		For Local importedMethod:TCompilerIrImportedMethod = EachIn importedClass.methods
			If importedMethod.name.ToLower() <> symbol.name.ToLower() Then Continue
			If importedMethod.parameters.length <> symbol.parameters.length Then Continue
			arityMatch = importedMethod
			arityMatchCount :+ 1
			Local matches:Int = True
			For Local index:Int = 0 Until importedMethod.parameters.length
				If Not GenericImportedParameterShapeMatches(importedMethod.parameters[index], symbol.parameters[index].semanticType) Then matches = False
				If importedMethod.parameters[index].passingMode <> symbol.parameters[index].passingMode Then matches = False
			Next
			If matches Then Return importedMethod
		Next
		If arityMatchCount = 1 Then Return arityMatch
		Return Null
	End Method

	Method GenericInterfaceMethodForCall:TCompilerIrInterfaceMethod(irInterface:TCompilerIrInterface, resolvedCall:TResolvedCall)
		If Not irInterface Or Not resolvedCall Or Not resolvedCall.routine Then Return Null
		Local arityMatch:TCompilerIrInterfaceMethod
		Local arityMatchCount:Int
		For Local interfaceMethod:TCompilerIrInterfaceMethod = EachIn irInterface.methods
			If interfaceMethod.name.ToLower() <> resolvedCall.routine.name.ToLower() Then Continue
			If interfaceMethod.parameters.length <> resolvedCall.parameterTypes.length Then Continue
			arityMatch = interfaceMethod
			arityMatchCount :+ 1
			Local matches:Int = True
			For Local index:Int = 0 Until interfaceMethod.parameters.length
				If Not GenericImportedParameterShapeMatches(interfaceMethod.parameters[index], resolvedCall.parameterTypes[index]) Then matches = False
				If index < resolvedCall.routine.parameters.length And interfaceMethod.parameters[index].passingMode <> resolvedCall.routine.parameters[index].passingMode Then matches = False
			Next
			If matches Then Return interfaceMethod
		Next
		If arityMatchCount = 1 Then Return arityMatch
		Return Null
	End Method

	Method GenericImportedMethodForCall:TCompilerIrImportedMethod(importedClass:TCompilerIrImportedClass, resolvedCall:TResolvedCall)
		If Not importedClass Or Not resolvedCall Or Not resolvedCall.routine Then Return Null
		Local arityMatch:TCompilerIrImportedMethod
		Local arityMatchCount:Int
		Local categoryMatch:TCompilerIrImportedMethod
		Local categoryMatchCount:Int
		For Local importedMethod:TCompilerIrImportedMethod = EachIn importedClass.methods
			If importedMethod.name.ToLower() <> resolvedCall.routine.name.ToLower() Then Continue
			If importedMethod.parameters.length <> resolvedCall.parameterTypes.length Then Continue
			arityMatch = importedMethod
			arityMatchCount :+ 1
			Local matches:Int = True
			Local categoriesMatch:Int = True
			For Local index:Int = 0 Until importedMethod.parameters.length
				If Not GenericImportedParameterShapeMatches(importedMethod.parameters[index], resolvedCall.parameterTypes[index]) Then matches = False
				If Not GenericImportedParameterCategoryMatches(importedMethod.parameters[index], resolvedCall.parameterTypes[index]) Then categoriesMatch = False
				If index < resolvedCall.routine.parameters.length And importedMethod.parameters[index].passingMode <> resolvedCall.routine.parameters[index].passingMode Then
					matches = False
					categoriesMatch = False
				End If
			Next
			If matches Then Return importedMethod
			If categoriesMatch Then categoryMatch = importedMethod; categoryMatchCount :+ 1
		Next
		' Imported generic symbols retain their defining Type parameters. The
		' canonical specialization IR has already substituted those parameters,
		' so a direct textual comparison can fail even though overload
		' resolution selected the only method of this name and arity.
		If categoryMatchCount = 1 Then Return categoryMatch
		If arityMatchCount = 1 Then Return arityMatch
		Return Null
	End Method

	Method GenericImportedParameterShapeMatches:Int(parameter:TCompilerIrParameter, semanticType:TSemanticType)
		If Not parameter Or Not semanticType Then Return False
		Local callable:TCallableSemanticType = TCallableSemanticType(semanticType)
		If callable Then
			If Not parameter.callableReturnType.length Or Not GenericIrSemanticTypeMatches(parameter.callableReturnType, callable.returnType) Or parameter.callableParameters.length <> callable.parameterTypes.length Then Return False
			For Local index:Int = 0 Until callable.parameterTypes.length
				If Not GenericIrSemanticTypeMatches(parameter.callableParameters[index].semanticType, callable.parameterTypes[index]) Then Return False
				Local mode:Int = PARAMETER_PASS_VALUE
				If index < callable.parameterModes.length Then mode = callable.parameterModes[index]
				If parameter.callableParameters[index].passingMode <> mode Then Return False
			Next
			Return parameter.callableCallingConvention.ToLower() = callable.callingConvention.ToLower()
		End If
		' A specialization records application-local nominal arguments by stable
		' runtime identity (for example @runtime-class:...), while overload
		' resolution retains the source-facing semantic Type. Use the same
		' identity-aware comparison as specialized constructor selection so
		' same-arity overloads remain distinguishable for those arguments.
		Return GenericIrSemanticTypeMatches(parameter.semanticType, semanticType)
	End Method

	Function GenericImportedParameterCategoryMatches:Int(parameter:TCompilerIrParameter, semanticType:TSemanticType)
		If Not parameter Or Not semanticType Then Return False
		If TCallableSemanticType(semanticType) Then Return parameter.callableReturnType.length > 0
		If TClosureSemanticType(semanticType) Then Return Not parameter.callableReturnType.length And parameter.semanticType.ToLower().StartsWith("closure<")
		Return parameter.semanticType.ToLower() = TypeName(semanticType).ToLower()
	End Function

	Method ImplicitImportedConstructor:TCompilerIrImportedConstructor(importedClass:TCompilerIrImportedClass, useSyntax:TSyntaxNode)
		If Not importedClass Then Return Null
		For Local known:TCompilerIrImportedConstructor = EachIn importedClass.constructors
			If Not known.parameters.length Then Return known
		Next
		Local constructor:TCompilerIrImportedConstructor = New TCompilerIrImportedConstructor
		constructor.constructorId = "icn" + nextImportedConstructorId
		nextImportedConstructorId :+ 1
		constructor.declaringImportedClassId = importedClass.importedClassId
		constructor.source = SourceOf(useSyntax)
		constructor.parameters = New TCompilerIrParameter[0]
		If options And CompilerEmbeddedTarget(options.targetPlatform) And importedClass.abiName.length Then
			constructor.objectNewAbiName = "_" + importedClass.abiName + "_New_ObjectNew"
		End If
		importedClass.constructors :+ [constructor]
		Return constructor
	End Method

	Method ImportedConstructorForClass:TCompilerIrImportedConstructor(owner:TCompilerIrImportedClass, symbol:TSymbol, parameterTypes:TSemanticType[], useSyntax:TSyntaxNode)
		If Not owner Then Return Null
		If owner.isGenericSpecialization Then
			For Local candidate:TCompilerIrImportedConstructor = EachIn owner.constructors
				If Not candidate.implementationAbiName.length Or candidate.parameters.length <> parameterTypes.length Then Continue
				Local matches:Int = True
				For Local index:Int = 0 Until parameterTypes.length
					If candidate.parameters[index].passingMode <> symbol.parameters[index].passingMode Or Not GenericIrSemanticTypeMatches(candidate.parameters[index].semanticType, parameterTypes[index]) Then
						matches = False
						Exit
					End If
				Next
				If matches Then Return candidate
			Next
			Return Null
		End If
		Local declaringType:TSymbol
		If symbol.containingScope Then declaringType = symbol.containingScope.owner
		If Not parameterTypes.length Or (declaringType And declaringType.externalName = owner.abiName) Then Return ImportedConstructor(symbol, useSyntax)
		Local inheritedName:String = TCompilerAbiNamer.InheritedConstructorName(owner.abiName, symbol)
		For Local known:TCompilerIrImportedConstructor = EachIn owner.constructors
			If known.implementationAbiName = inheritedName Then Return known
		Next
		Local inherited:TCompilerIrImportedConstructor = New TCompilerIrImportedConstructor
		inherited.constructorId = "icn" + nextImportedConstructorId
		nextImportedConstructorId :+ 1
		inherited.declaringImportedClassId = owner.importedClassId
		inherited.implementationAbiName = inheritedName
		inherited.abiName = inheritedName
		inherited.objectNewAbiName = inheritedName + "_ObjectNew"
		inherited.source = SourceOf(useSyntax)
		For Local index:Int = 0 Until parameterTypes.length
			Local parameter:TCompilerIrParameter = New TCompilerIrParameter
			parameter.symbolId = "icnp" + index
			parameter.name = "arg" + index
			parameter.semanticType = TypeName(parameterTypes[index])
			parameter.passingMode = symbol.parameters[index].passingMode
			PopulateParameterShape(parameter, parameterTypes[index])
			inherited.parameters :+ [parameter]
		Next
		owner.constructors :+ [inherited]
		Return inherited
	End Method

	Method ImportedConstructorParametersSupported:Int(symbol:TSymbol)
		For Local parameter:TSemanticParameter = EachIn symbol.parameters
			If Not parameter Or Not IsSupportedAbiParameterType(parameter.semanticType) Then Return False
			If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then Return False
		Next
		Return True
	End Method

	Method ImportedConstructor:TCompilerIrImportedConstructor(symbol:TSymbol, useSyntax:TSyntaxNode)
		If Not symbol Or Not symbol.isImported Or symbol.kind <> SYMBOL_ROUTINE Or symbol.name.ToLower() <> "new" Then Return Null
		If Not symbol.interfaceRecord Or symbol.interfaceRecord.kind <> INTERFACE_RECORD_METHOD Then Return Null
		Local known:TCompilerIrImportedConstructor = TCompilerIrImportedConstructor(importedConstructorsBySymbol.ValueForKey(symbol))
		If known Then Return known
		Local owner:TSymbol
		If symbol.containingScope Then owner = symbol.containingScope.owner
		Local importedClass:TCompilerIrImportedClass = EnsureImportedClass(owner)
		If Not importedClass Then Return Null
		If symbol.genericArity <> 0 Then
			AddUnsupported("BMXC1177", TBccMessages.IrLoweringGenericImportedConstructorRequiresSpecialization(), useSyntax)
			Return Null
		End If
		If Not ImportedConstructorParametersSupported(symbol) Then
			AddUnsupported("BMXC1178", TBccMessages.IrLoweringImportedConstructorParameterTypeUnsupported(), useSyntax)
			Return Null
		End If
		If Not symbol.externalName.length Then
			AddUnsupported("BMXC1179", TBccMessages.IrLoweringImportedConstructorAbiNameMissing(), useSyntax)
			Return Null
		End If
		Local constructor:TCompilerIrImportedConstructor = New TCompilerIrImportedConstructor
		constructor.constructorId = "icn" + nextImportedConstructorId
		nextImportedConstructorId :+ 1
		constructor.declaringImportedClassId = importedClass.importedClassId
		constructor.abiName = symbol.externalName
		constructor.implementationAbiName = constructor.abiName
		If Not constructor.implementationAbiName.StartsWith("_") Then constructor.implementationAbiName = "_" + constructor.implementationAbiName
		If symbol.parameters.length Then
			constructor.objectNewAbiName = constructor.implementationAbiName + "_ObjectNew"
			If TCompilerAbiNamer.Sanitize(constructor.objectNewAbiName) <> constructor.objectNewAbiName Then
				AddUnsupported("BMXC1179", TBccMessages.IrLoweringImportedConstructorAllocationAbiNameRequiresLinkerRepresentation(), useSyntax)
				Return Null
			End If
		End If
		constructor.source = SourceForSymbol(symbol)
		constructor.metadata = MetadataOf(symbol)
		constructor.parameters = New TCompilerIrParameter[symbol.parameters.length]
		For Local index:Int = 0 Until symbol.parameters.length
			Local sourceParameter:TSemanticParameter = symbol.parameters[index]
			Local irParameter:TCompilerIrParameter = New TCompilerIrParameter
			irParameter.symbolId = "icnp" + index
			If sourceParameter.symbol Then irParameter.name = sourceParameter.symbol.name Else irParameter.name = "arg" + index
			irParameter.semanticType = TypeName(sourceParameter.semanticType)
			irParameter.passingMode = sourceParameter.passingMode
			PopulateParameterShape(irParameter, sourceParameter.semanticType)
			constructor.parameters[index] = irParameter
		Next
		importedConstructorsBySymbol.Insert(symbol, constructor)
		importedClass.constructors :+ [constructor]
		Return constructor
	End Method

	Function ImportedMethodSlotName:String(symbol:TSymbol, owner:TSymbol)
		If Not symbol Or Not owner Or Not symbol.externalName.length Or Not owner.externalName.length Then Return ""
		Local prefix:String = owner.externalName + "_"
		Local suffix:String
		If symbol.externalName.StartsWith(prefix) Then
			suffix = symbol.externalName[prefix.length..]
		Else
			prefix = "_" + owner.externalName + "_"
			If symbol.externalName.StartsWith(prefix) Then suffix = symbol.externalName[prefix.length..]
		End If
		If Not suffix.length Then Return ""
		Local slotName:String = "m_" + suffix
		If TCompilerAbiNamer.Sanitize(slotName) <> slotName Then Return ""
		Return slotName
	End Function

	Method ResolveExternalGlobal:TCompilerIrExternalGlobal(symbol:TSymbol, useSyntax:TSyntaxNode)
		If Not symbol Or (Not symbol.isImported And Not symbol.isExternal) Or symbol.kind <> SYMBOL_GLOBAL Then Return Null
		If symbol.isExternal And Not symbol.isImported And TClosureSemanticType(symbol.declaredType) Then
			AddUnsupported("BMXC1244", TBccMessages.IrLoweringClosureNativeAbiRepresentationMissing(), useSyntax)
			Return Null
		End If
		If Not symbol.externalName.length Then
			AddUnsupported("BMXC1121", TBccMessages.IrLoweringImportedGlobalAbiNameMissing(symbol.QualifiedName()), useSyntax)
			Return Null
		End If
		Local linkerName:String = symbol.externalName
		Local suppressNativePrototype:Int
		If TCompilerAbiNamer.Sanitize(linkerName) <> linkerName Then
			If symbol.externalName.Trim().EndsWith("!") Then
				linkerName = ExternalRoutineLinkerName(symbol.externalName)
				suppressNativePrototype = linkerName.length > 0
			Else
				linkerName = ""
			End If
		End If
		If Not linkerName.length Then
			AddUnsupported("BMXC1115", TBccMessages.IrLoweringImportedNativeAbiNameRequiresLinkerRepresentation(symbol.externalName), useSyntax)
			Return Null
		End If
		If Not IsSupportedAbiParameterType(symbol.declaredType) Then
			AddUnsupported("BMXC1122", TBccMessages.IrLoweringImportedGlobalTypeOutsideAbiSlice(TypeName(symbol.declaredType)), useSyntax)
			Return Null
		End If
		Local existing:TCompilerIrExternalGlobal = TCompilerIrExternalGlobal(externalGlobalsBySymbol.ValueForKey(symbol))
		If existing Then Return existing
		Local externalGlobal:TCompilerIrExternalGlobal = New TCompilerIrExternalGlobal
		externalGlobal.symbolId = "extg" + nextExternalGlobalId
		nextExternalGlobalId :+ 1
		externalGlobal.sourceName = symbol.name
		externalGlobal.abiName = linkerName
		externalGlobal.suppressNativePrototype = suppressNativePrototype
		If suppressNativePrototype And TCallableSemanticType(symbol.declaredType) Then externalGlobal.nativeCallableCast = ExternalRoutineNativeCallableCast(symbol.externalName)
		externalGlobal.originModule = symbol.originModule
		externalGlobal.isPublished = Not symbol.isImported And symbol.visibility = VISIBILITY_PUBLIC And analysis And analysis.model And analysis.model.moduleName.length > 0
		externalGlobal.semanticType = TypeName(symbol.declaredType)
		Local callableType:TCallableSemanticType = TCallableSemanticType(symbol.declaredType)
		If callableType Then
			externalGlobal.callableReturnType = TypeName(callableType.returnType)
			externalGlobal.callableParameters = CallableParameters(callableType)
			externalGlobal.callableCallingConvention = callableType.callingConvention
		End If
		externalGlobal.isReadOnly = symbol.isReadOnly
		If symbol.declaration Then
			externalGlobal.source = SourceOf(symbol.declaration)
		Else
			externalGlobal.source = New TCompilerSourceLocation
			externalGlobal.source.path = symbol.originPath
		End If
		externalGlobalsBySymbol.Insert(symbol, externalGlobal)
		result.externalGlobals :+ [externalGlobal]
		Return externalGlobal
	End Method

	Method RegisterStringLiteral:TCompilerIrStringLiteral(token:TSyntaxToken, syntax:TSyntaxNode)
		Local value:String = TConstantEvaluator.DecodeString(token.text, token.kind = TOKEN_MULTILINE_STRING_LITERAL)
		Return RegisterStringValue(value, SourceOf(syntax))
	End Method

	Method RegisterStringValue:TCompilerIrStringLiteral(value:String, source:TCompilerSourceLocation)
		Local existing:TCompilerIrStringLiteral = TCompilerIrStringLiteral(stringLiteralsByValue.ValueForKey(value))
		If existing Then Return existing
		Local literal:TCompilerIrStringLiteral = New TCompilerIrStringLiteral
		literal.literalId = "str" + nextStringLiteralId
		nextStringLiteralId :+ 1
		literal.value = value
		literal.source = source
		stringLiteralsByValue.Insert(value, literal)
		result.stringLiterals :+ [literal]
		Return literal
	End Method

	Method SymbolForDeclaration:TSymbol(declaration:TSyntaxNode)
		If Not declaration Or Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return Null
		For Local symbol:TSymbol = EachIn analysis.model.globalScope.declaredSymbols
			If symbol.declaration = declaration Then Return symbol
		Next
		Return Null
	End Method

	Method HasGlobalStorage:Int()
		If Not result Then Return False
		For Local routine:TCompilerIrFunction = EachIn result.functions
			If Not routine Or Not routine.body Then Continue
			For Local statement:TCompilerIrStatement = EachIn routine.body.statements
				Local variable:TCompilerIrVariableDeclaration = TCompilerIrVariableDeclaration(statement)
				If variable And variable.storage = "global" Then Return True
			Next
		Next
		Return False
	End Method

	Method MetadataOf:TCompilerIrMetadataEntry[](symbol:TSymbol)
		Local values:TCompilerIrMetadataEntry[] = New TCompilerIrMetadataEntry[0]
		If Not symbol Or Not symbol.metadata Then Return values
		For Local sourceEntry:TDeclarationMetadataEntry = EachIn symbol.metadata.entries
			Local entry:TCompilerIrMetadataEntry = New TCompilerIrMetadataEntry
			entry.key = sourceEntry.key
			entry.value = sourceEntry.value
			entry.writtenValue = sourceEntry.writtenValue
			entry.source = New TCompilerSourceLocation
			entry.source.path = symbol.originPath
			entry.source.span = sourceEntry.span
			values :+ [entry]
		Next
		Return values
	End Method

	Function InitializationStep:TCompilerIrInitializationStep(kind:Int, dependency:TCompilerIrDependency, source:TCompilerSourceLocation)
		Local stepValue:TCompilerIrInitializationStep = New TCompilerIrInitializationStep
		stepValue.kind = kind
		stepValue.dependency = dependency
		stepValue.source = source
		Return stepValue
	End Function

	Function ModuleUnitName:String(moduleName:String)
		Local normalized:String = moduleName.ToLower()
		Local dot:Int = normalized.FindLast(".")
		Local suffix:String = normalized
		If dot >= 0 Then suffix = normalized[dot + 1..]
		Return ModuleSourceUnitName(normalized, suffix)
	End Function

	Function ModuleSourceUnitName:String(moduleName:String, sourceUnitName:String)
		Local normalized:String = moduleName.ToLower()
		If Not sourceUnitName.length Then
			Local dot:Int = normalized.FindLast(".")
			sourceUnitName = normalized
			If dot >= 0 Then sourceUnitName = normalized[dot + 1..]
		End If
		Return TCompilerAbiNamer.Sanitize("__bb_" + normalized + "_" + sourceUnitName.ToLower())
	End Function

	' Preserve a readable path component while supplementing nested paths with
	' a digest. Sanitization alone would make a/b.bmx and a_b.bmx identical.
	Function SourceUnitIdentity:String(sourceUnitPath:String)
		Local normalized:String = sourceUnitPath.Replace("\\", "/").ToLower()
		While normalized.StartsWith("./")
			normalized = normalized[2..]
		Wend
		If normalized.Find("/") < 0 Then Return normalized
		Return normalized + "_" + SourceUnitPathHash(normalized)
	End Function

	Function SourceUnitPathHash:String(value:String)
		' FNV-1a provides the same small, dependency-free stable suffix in bmk
		' and compiler.mod. It is identity reinforcement, not a security hash.
		Local hash:ULong = $CBF29CE484222325:ULong
		For Local index:Int = 0 Until value.length
			hash :~ ULong(value[index])
			hash :* $100000001B3:ULong
		Next
		Return String(hash)
	End Function

	Method ResolveQuotedSourceUnitPath:String(logicalName:String, dependency:TInterfaceDependency = Null)
		' Prefer the resolved interface identity.  It remains correct for
		' imports written inside included files and for dependencies interned
		' first through another relative route.
		If dependency And dependency.path.length And analysis And analysis.snapshot And analysis.snapshot.rootDocument Then
			Local rootPath:String = analysis.snapshot.rootDocument.path.Replace("\\", "/")
			Local rootUnitPath:String = StripDir(rootPath)
			If options And options.sourceUnitPath.length Then rootUnitPath = options.sourceUnitPath.Replace("\\", "/")
			While rootUnitPath.StartsWith("./")
				rootUnitPath = rootUnitPath[2..]
			Wend
			If rootPath.ToLower().EndsWith(rootUnitPath.ToLower()) Then
				Local sourceRoot:String = rootPath[..rootPath.length - rootUnitPath.length]
				Local targetSource:String = TCompilationSnapshotBuilder.InterfaceSourcePath(dependency.path).Replace("\\", "/")
				Local declaredSource:String = InterfaceDeclaredSourceSpelling(dependency.interfaceFile, targetSource)
				If declaredSource.length Then targetSource = declaredSource
				If targetSource.ToLower().StartsWith(sourceRoot.ToLower()) Then
					Local resolvedUnitPath:String = targetSource[sourceRoot.length..]
					While resolvedUnitPath.StartsWith("/")
						resolvedUnitPath = resolvedUnitPath[1..]
					Wend
					' Header paths are filesystem paths, not case-insensitive source
					' identities. Preserve the spelling supplied by the resolved
					' interface so case-sensitive hosts can open generated headers.
					If resolvedUnitPath.length Then Return resolvedUnitPath
				End If
			End If
		End If
		Local basePath:String
		If options Then basePath = options.sourceUnitPath.Replace("\\", "/")
		Local baseDirectory:String = ExtractDir(basePath)
		Local candidate:String = logicalName.Replace("\\", "/")
		If baseDirectory.length Then candidate = baseDirectory + "/" + candidate
		Local parts:String[] = candidate.Split("/")
		Local normalized:String[] = New String[0]
		For Local part:String = EachIn parts
			If Not part.length Or part = "." Then Continue
			If part = ".." Then
				If Not normalized.length Then Return ""
				normalized = normalized[..normalized.length - 1]
			Else
				normalized :+ [part]
			End If
		Next
		Local resultPath:String
		For Local index:Int = 0 Until normalized.length
			If index Then resultPath :+ "/"
			resultPath :+ normalized[index]
		Next
		Return resultPath
	End Method

	Function InterfaceDeclaredSourceSpelling:String(interfaceFile:TInterfaceFile, targetSource:String)
		If Not interfaceFile Or Not targetSource.length Then Return ""
		Return RecordDeclaredSourceSpelling(interfaceFile.declarations, targetSource.Replace("\\", "/").ToLower())
	End Function

	Function RecordDeclaredSourceSpelling:String(records:TInterfaceRecord[], normalizedTarget:String)
		For Local record:TInterfaceRecord = EachIn records
			If Not record Then Continue
			If record.originPath.length Then
				Local originPath:String = record.originPath.Replace("\\", "/")
				If originPath.ToLower() = normalizedTarget Then Return originPath
			End If
			Local nested:String = RecordDeclaredSourceSpelling(record.members, normalizedTarget)
			If nested.length Then Return nested
		Next
		Return ""
	End Function

	Method SourceOf:TCompilerSourceLocation(syntax:TSyntaxNode)
		Local source:TCompilerSourceLocation = New TCompilerSourceLocation
		If syntax Then source.span = syntax.span
		For Local index:Int = 0 Until navigators.length
			If navigators[index] And navigators[index].ContainsNode(syntax) Then
				source.path = documents[index].path
				PopulateSourcePosition(source, documents[index])
				Return source
			End If
		Next
		If analysis And analysis.syntaxTree Then
			source.path = analysis.syntaxTree.source.path
			If documents.length Then PopulateSourcePosition(source, documents[0])
		End If
		Return source
	End Method

	Method SourceForSymbol:TCompilerSourceLocation(symbol:TSymbol)
		If symbol And symbol.declaration Then
			Local declaredSource:TCompilerSourceLocation = SourceOf(symbol.declaration)
			If declaredSource.span Then Return declaredSource
			' Some Extern declarations have catalogue provenance but no aggregate
			' declaration span. Preserve that line rather than reporting only the file.
			If symbol.originPath.length Then declaredSource.path = symbol.originPath
			declaredSource.line = symbol.originLine
			declaredSource.column = symbol.originColumn
			declaredSource.debugSourceId = RegisterDebugSource(declaredSource.path)
			Return declaredSource
		End If
		Local source:TCompilerSourceLocation = New TCompilerSourceLocation
		If symbol Then
			source.path = symbol.originPath
			source.line = symbol.originLine
			source.column = symbol.originColumn
			source.debugSourceId = RegisterDebugSource(source.path)
		End If
		Return source
	End Method

	Method PopulateSourcePosition(source:TCompilerSourceLocation, document:TSourceDocumentModel)
		If Not source Or Not document Or Not document.tree Then Return
		If source.span Then
			Local position:TSourcePosition = document.tree.source.Position(source.span.start)
			source.line = position.line + 1
			source.column = position.column
		End If
		source.debugSourceId = RegisterDebugSource(source.path)
	End Method

	Method RegisterDebugSource:ULong(path:String)
		If Not options Or Not options.debugInstrumentation Or Not path.length Then Return 0
		Local normalized:String = path.Replace("\", "/")
		Local existing:TCompilerIrDebugSource = TCompilerIrDebugSource(debugSourcesByPath.ValueForKey(normalized))
		If existing Then Return existing.sourceId
		Local debugSource:TCompilerIrDebugSource = New TCompilerIrDebugSource
		debugSource.path = normalized
		debugSource.sourceId = DebugSourceHash(normalized)
		debugSourcesByPath.Insert(normalized, debugSource)
		result.debugSources :+ [debugSource]
		Return debugSource.sourceId
	End Method

	Function DebugSourceHash:ULong(path:String)
		Local hash:ULong = $cbf29ce484222325:ULong
		For Local index:Int = 0 Until path.length
			hash :~ ULong(path[index])
			hash :* 1099511628211:ULong
		Next
		If hash = 0 Then hash = 1
		Return hash
	End Function

	Method AddUnsupported(code:String, message:TLocalisedMessage, syntax:TSyntaxNode)
		Local source:TCompilerSourceLocation = SourceOf(syntax)
		diagnostics :+ [TCompilerDiagnostic.Create(code, message, source.path, source.span, source.line, source.column)]
	End Method

	Function TypeName:String(semanticType:TSemanticType)
		If semanticType Then Return semanticType.DisplayName()
		Return "?"
	End Function

	Method IsSupportedReturnType:Int(returnType:TSemanticType)
		If IsVoidType(returnType) Then Return True
		If TCallableSemanticType(returnType) Then Return IsSupportedCallableType(TCallableSemanticType(returnType))
		If TClosureSemanticType(returnType) Then Return IsSupportedClosureType(TClosureSemanticType(returnType))
		Return IsSupportedValueType(returnType)
	End Method

	Function IsVoidType:Int(semanticType:TSemanticType)
		Return TBuiltinSemanticType(semanticType) And semanticType.DisplayName().ToLower() = "void"
	End Function

	Method IsSupportedValueType:Int(semanticType:TSemanticType)
		If TClosureSemanticType(semanticType) Then Return IsSupportedClosureType(TClosureSemanticType(semanticType))
		If EnumForType(semanticType) Then Return True
		If StructForType(semanticType) Then Return True
		If ImportedStructForType(semanticType) Then Return True
		' Interface layouts are completed before source class shells are built.
		' Accept an ordinary nominal managed reference from its semantic identity
		' so an Interface may mention a source Type declared in the same module.
		Local namedReference:TNamedSemanticType = TNamedSemanticType(semanticType)
		If namedReference And namedReference.symbol And namedReference.symbol.kind = SYMBOL_INTERFACE And namedReference.symbol.isExternal Then Return EnsureInterfaceShell(namedReference.symbol) <> Null
		If namedReference And namedReference.symbol And Not namedReference.symbol.isImported And namedReference.symbol.genericArity = 0 Then
			If namedReference.symbol.kind = SYMBOL_TYPE Or namedReference.symbol.kind = SYMBOL_INTERFACE Then Return True
		End If
		If IsObjectReferenceType(semanticType) Then Return True
		If namedReference And namedReference.symbol And namedReference.symbol.kind = SYMBOL_INTERFACE And namedReference.typeArguments.length Then
			RegisterOpaqueInterfaceType(TypeName(semanticType))
			Return True
		End If
		Local arrayType:TArraySemanticType = TArraySemanticType(semanticType)
		If arrayType Then Return arrayType.rank > 0 And IsSupportedArrayElementType(arrayType.elementType)
		Local pointer:TPointerSemanticType = TPointerSemanticType(semanticType)
		If pointer Then Return IsSupportedPointerElementType(pointer.elementType)
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(semanticType)
		If Not builtin Then Return False
		Select builtin.name.ToLower()
			Case "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t", "wparam", "lparam", "float", "double", "float64", "int128", "float128", "double128", "string"
				Return True
		End Select
		Return False
	End Method

	Method RegisterOpaqueInterfaceType(typeName:String)
		If Not result Or Not typeName.length Then Return
		For Local existing:String = EachIn result.opaqueInterfaceTypes
			If existing.ToLower() = typeName.ToLower() Then Return
		Next
		result.opaqueInterfaceTypes :+ [typeName]
	End Method

	Function IsSupportedEnumUnderlyingType:Int(semanticType:TSemanticType)
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(semanticType)
		If Not builtin Then Return False
		Select builtin.name.ToLower()
			Case "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t"
				Return True
		End Select
		Return False
	End Function

	Method IsSupportedAbiParameterType:Int(semanticType:TSemanticType)
		If IsSupportedValueType(semanticType) Then Return True
		If IsSupportedStaticArrayType(TStaticArraySemanticType(semanticType)) Then Return True
		Return IsSupportedCallableType(TCallableSemanticType(semanticType))
	End Method

	Method IsSupportedCallableType:Int(callable:TCallableSemanticType)
		If Not callable Or TCallableSemanticType(callable.returnType) Or Not IsSupportedReturnType(callable.returnType) Then Return False
		For Local index:Int = 0 Until callable.parameterTypes.length
			Local nestedCallable:TCallableSemanticType = TCallableSemanticType(callable.parameterTypes[index])
			If nestedCallable Then
				If Not IsSupportedCallableType(nestedCallable) Then Return False
			Else If Not IsSupportedValueType(callable.parameterTypes[index]) And Not IsSupportedStaticArrayType(TStaticArraySemanticType(callable.parameterTypes[index])) Then
				Return False
			End If
			If index < callable.parameterModes.length Then
				If callable.parameterModes[index] <> PARAMETER_PASS_VALUE And callable.parameterModes[index] <> PARAMETER_PASS_VAR Then Return False
				If callable.parameterModes[index] = PARAMETER_PASS_VAR And (nestedCallable Or Not IsSupportedValueType(callable.parameterTypes[index])) Then Return False
			End If
		Next
		Return True
	End Method

	Method IsSupportedClosureType:Int(closure:TClosureSemanticType)
		Return closure And closure.signature And closure.signature.callingConvention = CALLING_CONVENTION_C And IsSupportedCallableType(closure.signature)
	End Method

	Method IsSupportedParameterMode:Int(parameter:TSemanticParameter)
		If Not parameter Then Return False
		If parameter.passingMode = PARAMETER_PASS_VALUE Then Return True
		Return parameter.passingMode = PARAMETER_PASS_VAR And IsSupportedValueType(parameter.semanticType)
	End Method

	Method PopulateParameterShape(parameter:TCompilerIrParameter, semanticType:TSemanticType)
		If Not parameter Then Return
		Local staticArrayType:TStaticArraySemanticType = TStaticArraySemanticType(semanticType)
		If staticArrayType Then
			parameter.isStaticArray = True
			parameter.staticArrayElementType = TypeName(staticArrayType.elementType)
			parameter.staticArrayLength = staticArrayType.length
			Local staticArrayStruct:TCompilerIrStruct = StructForType(staticArrayType.elementType)
			Local staticArrayImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(staticArrayType.elementType)
			If staticArrayStruct Then parameter.staticArrayStructId = staticArrayStruct.structId
			If staticArrayImportedStruct Then parameter.staticArrayImportedStructId = staticArrayImportedStruct.importedStructId
			Return
		End If
		PopulateCallableShape(parameter, semanticType)
	End Method

	Method PopulateCallableShape(parameter:TCompilerIrParameter, semanticType:TSemanticType)
		Local callable:TCallableSemanticType = TCallableSemanticType(semanticType)
		If Not callable Then Return
		parameter.callableReturnType = TypeName(callable.returnType)
		parameter.callableParameters = CallableParameters(callable)
		parameter.callableCallingConvention = callable.callingConvention
	End Method

	Method PopulateParameterDefault(irParameter:TCompilerIrParameter, parameter:TSemanticParameter)
		If Not irParameter Or Not parameter Or Not parameter.optional Or Not parameter.defaultValue Then Return
		irParameter.defaultKind = parameter.defaultValue.kind
		Select parameter.defaultValue.kind
			Case CONSTANT_VALUE_INTEGER, CONSTANT_VALUE_FLOAT
				irParameter.defaultText = parameter.defaultValue.DisplayValue()
			Case CONSTANT_VALUE_STRING
				irParameter.defaultStringValue = parameter.defaultValue.stringValue
			Case CONSTANT_VALUE_CALLABLE
				Local callableSymbol:TSymbol = parameter.defaultValue.callableSymbol
				If callableSymbol Then
					Local sourceRoutine:TCompilerIrFunction = TCompilerIrFunction(functionsBySymbol.ValueForKey(callableSymbol))
					If sourceRoutine Then
						irParameter.defaultCallableAbiName = sourceRoutine.abiName
					Else
						irParameter.defaultCallableAbiName = callableSymbol.externalName
					End If
				End If
		End Select
	End Method

	Method CallableParameters:TCompilerIrParameter[](callable:TCallableSemanticType)
		If Not callable Then Return New TCompilerIrParameter[0]
		Local result:TCompilerIrParameter[] = New TCompilerIrParameter[callable.parameterTypes.length]
		For Local index:Int = 0 Until callable.parameterTypes.length
			Local parameter:TCompilerIrParameter = New TCompilerIrParameter
			parameter.symbolId = "cp" + index
			parameter.name = "arg" + index
			parameter.semanticType = TypeName(callable.parameterTypes[index])
			If index < callable.parameterModes.length Then parameter.passingMode = callable.parameterModes[index]
			PopulateParameterShape(parameter, callable.parameterTypes[index])
			result[index] = parameter
		Next
		Return result
	End Method

	Method ApplyCallableParameterNames(parameters:TCompilerIrParameter[], syntax:TCallableTypeSyntax)
		If Not syntax Then Return
		For Local index:Int = 0 Until parameters.length
			If index >= syntax.parameters.length Or Not syntax.parameters[index].nameToken Then Continue
			parameters[index].name = syntax.parameters[index].nameToken.text
		Next
	End Method

	Function IsNumericType:Int(semanticType:TSemanticType)
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(semanticType)
		If Not builtin Then Return False
		If TGenericCapabilityRules.HasCapability(TGenericCapabilityRules.KindForName(builtin.name), GENERIC_CAPABILITY_NUMERIC) Then Return True
		Select builtin.name.ToLower()
			Case "wparam", "lparam", "float64" Return True
		End Select
		Return False
	End Function

	Method IsSupportedStaticArrayType:Int(staticArrayType:TStaticArraySemanticType)
		' Callable signatures can retain their own StaticArray type instance.
		' Resolve a named constant extent here as a defensive finalization step;
		' the compile-time pass has already bound and validated the expression.
		If staticArrayType And staticArrayType.length <= 0 And staticArrayType.boundSyntax And staticArrayType.boundSyntax.lengthExpression Then
			Local extent:TConstantValue = TConstantEvaluator.EvaluateExpressionValue(analysis.model, staticArrayType.boundSyntax.lengthExpression)
			If extent And extent.kind = CONSTANT_VALUE_INTEGER Then staticArrayType.length = extent.integerValue
		End If
		Return staticArrayType And staticArrayType.length > 0 And (IsNumericType(staticArrayType.elementType) Or EnumForType(staticArrayType.elementType) Or (IsPointerType(staticArrayType.elementType) And IsSupportedPointerElementType(staticArrayType.elementType)) Or IsManagedReferenceType(staticArrayType.elementType) Or StructForType(staticArrayType.elementType) Or ImportedStructForType(staticArrayType.elementType))
	End Method

	Function PublishedStructElementInitializerName:String(abiName:String)
		If Not abiName.length Then Return ""
		Return "bbStructElementInit_" + abiName
	End Function

	Method IsSupportedStructFieldType:Int(semanticType:TSemanticType)
		If TPointerSemanticType(semanticType) Then Return IsSupportedPointerElementType(TPointerSemanticType(semanticType).elementType)
		If IsSupportedCallableType(TCallableSemanticType(semanticType)) Then Return True
		If EnumForType(semanticType) Then Return True
		If StructForType(semanticType) Then Return True
		If ImportedStructForType(semanticType) Then Return True
		Return IsNumericType(semanticType) Or IsManagedReferenceType(semanticType)
	End Method

	Method StructForType:TCompilerIrStruct(semanticType:TSemanticType)
		Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
		If named And named.symbol And named.symbol.kind = SYMBOL_STRUCT Then Return TCompilerIrStruct(structsBySymbol.ValueForKey(named.symbol))
		Return Null
	End Method

	Method ImportedStructForType:TCompilerIrImportedStruct(semanticType:TSemanticType)
		Local genericStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(genericStructsByTypeName.ValueForKey(TypeName(semanticType).ToLower()))
		If genericStruct Then Return genericStruct
		Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
		If named And named.symbol And named.symbol.kind = SYMBOL_STRUCT And named.symbol.isImported Then Return EnsureImportedStruct(named.symbol)
		Return Null
	End Method

	Method EnsureImportedStruct:TCompilerIrImportedStruct(symbol:TSymbol)
		If Not symbol Or symbol.kind <> SYMBOL_STRUCT Or Not symbol.isImported Then Return Null
		Local known:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsBySymbol.ValueForKey(symbol))
		If known And completedImportedStructLayouts.Contains(symbol) Then Return known
		If known And visitingImportedStructLayouts.Contains(symbol) Then
			AddUnsupported("BMXC1192", TBccMessages.IrLoweringImportedStructValueLayoutCycle(symbol.name), symbol.declaration)
			Return known
		End If
		If symbol.genericArity <> 0 Then
			AddUnsupported("BMXC1197", TBccMessages.IrLoweringGenericImportedStructRequiresSpecialization(symbol.QualifiedName()), symbol.declaration)
			Return Null
		End If
		If Not symbol.externalName.length Or TCompilerAbiNamer.Sanitize(symbol.externalName) <> symbol.externalName Then
			AddUnsupported("BMXC1198", TBccMessages.IrLoweringImportedStructAbiNameMissing(symbol.QualifiedName()), symbol.declaration)
			Return Null
		End If
		Local existing:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsByAbiName.ValueForKey(symbol.externalName.ToLower()))
		If existing Then
			importedStructsBySymbol.Insert(symbol, existing)
			Return existing
		End If
		Local importedStruct:TCompilerIrImportedStruct = New TCompilerIrImportedStruct
		importedStruct.importedStructId = "ist" + nextImportedStructId
		nextImportedStructId :+ 1
		importedStruct.name = symbol.name
		importedStruct.abiName = symbol.externalName
		importedStruct.elementInitializerAbiName = PublishedStructElementInitializerName(symbol.externalName)
		importedStruct.semanticType = TypeName(symbol.declaredType)
		importedStruct.originModule = symbol.originModule
		importedStruct.source = SourceForSymbol(symbol)
		importedStruct.metadata = MetadataOf(symbol)
		importedStructsBySymbol.Insert(symbol, importedStruct)
		importedStructsByAbiName.Insert(symbol.externalName.ToLower(), importedStruct)
		result.importedStructs :+ [importedStruct]
		visitingImportedStructLayouts.Insert(symbol, symbol)
		If symbol.memberScope Then
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If Not member Then Continue
				If member.kind = SYMBOL_FIELD Then
					Local staticArrayType:TStaticArraySemanticType = TStaticArraySemanticType(member.declaredType)
					Local fieldElementType:TSemanticType = member.declaredType
					If staticArrayType Then fieldElementType = staticArrayType.elementType
					Local nestedStruct:TCompilerIrStruct
					Local nestedImportedStruct:TCompilerIrImportedStruct
					Local named:TNamedSemanticType = TNamedSemanticType(fieldElementType)
					If named And named.symbol And named.symbol.kind = SYMBOL_STRUCT Then
						nestedStruct = StructForType(fieldElementType)
						nestedImportedStruct = ImportedStructForType(fieldElementType)
					End If
					Local supportedField:Int
					If staticArrayType Then
						supportedField = IsSupportedStaticArrayType(staticArrayType)
					Else
						supportedField = nestedStruct <> Null Or nestedImportedStruct <> Null
						If Not supportedField Then supportedField = IsSupportedStructFieldType(member.declaredType)
					End If
					If Not supportedField Then
						AddUnsupported("BMXC1199", TBccMessages.IrLoweringImportedStructFieldTypeOutsideLayout(TypeName(member.declaredType)), member.declaration)
						Continue
					End If
					Local fieldRecord:TCompilerIrImportedField = New TCompilerIrImportedField
					fieldRecord.fieldId = "isf" + nextImportedStructFieldId
					nextImportedStructFieldId :+ 1
					fieldRecord.declaringImportedStructId = importedStruct.importedStructId
					fieldRecord.name = member.name
					fieldRecord.abiName = TCompilerAbiNamer.Sanitize("_" + symbol.externalName.ToLower() + "_" + member.name.ToLower())
					fieldRecord.semanticType = TypeName(member.declaredType)
					Local callableType:TCallableSemanticType = TCallableSemanticType(member.declaredType)
					If callableType Then
						fieldRecord.callableReturnType = TypeName(callableType.returnType)
						fieldRecord.callableParameters = CallableParameters(callableType)
						fieldRecord.callableCallingConvention = callableType.callingConvention
					End If
					If staticArrayType Then
						fieldRecord.isStaticArray = True
						fieldRecord.staticArrayElementType = TypeName(fieldElementType)
						fieldRecord.staticArrayLength = staticArrayType.length
						If nestedStruct Then fieldRecord.staticArrayStructId = nestedStruct.structId
						If nestedImportedStruct Then fieldRecord.staticArrayImportedStructId = nestedImportedStruct.importedStructId
					Else
						If nestedStruct Then fieldRecord.structId = nestedStruct.structId
						If nestedImportedStruct Then fieldRecord.importedStructId = nestedImportedStruct.importedStructId
					End If
					fieldRecord.visibility = member.visibility
					fieldRecord.isReadOnly = member.isReadOnly
					fieldRecord.source = SourceForSymbol(member)
					fieldRecord.metadata = MetadataOf(member)
					If Not staticArrayType And IsManagedReferenceType(member.declaredType) Then importedStruct.containsManagedReferences = True
					If nestedStruct And nestedStruct.containsManagedReferences Then importedStruct.containsManagedReferences = True
					If nestedImportedStruct And nestedImportedStruct.containsManagedReferences Then importedStruct.containsManagedReferences = True
					importedStructFieldsBySymbol.Insert(member, fieldRecord)
					importedStruct.fields :+ [fieldRecord]
				End If
			Next
		End If
		visitingImportedStructLayouts.Remove(symbol)
		completedImportedStructLayouts.Insert(symbol, symbol)
		If symbol.memberScope Then
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If member And member.kind = SYMBOL_ROUTINE And member.genericArity = 0 Then ImportedStructRoutine(member, member.declaration)
			Next
		End If
		' Struct storage always has a value-default construction path, even when
		' the source declares only parameterized New overloads.  Production
		' snapshots do not publish that helper as a separate New() record, but
		' their ABI still owns <struct>_New_ObjectNew.  Reconstruct the implicit
		' helper here instead of treating a missing interface record as a missing
		' language capability.
		Local hasZeroArgumentConstructor:Int
		For Local routine:TCompilerIrImportedStructRoutine = EachIn importedStruct.routines
			If routine.isConstructor And Not routine.parameters.length Then hasZeroArgumentConstructor = True; Exit
		Next
		If Not hasZeroArgumentConstructor Then
			Local defaultConstructor:TCompilerIrImportedStructRoutine = New TCompilerIrImportedStructRoutine
			defaultConstructor.routineId = importedStruct.importedStructId + "_default_new"
			defaultConstructor.name = "New"
			defaultConstructor.objectNewAbiName = importedStruct.abiName + "_New_ObjectNew"
			defaultConstructor.returnType = importedStruct.semanticType
			defaultConstructor.isConstructor = True
			defaultConstructor.source = importedStruct.source
			importedStruct.routines :+ [defaultConstructor]
		End If
		Return importedStruct
	End Method

	Method ImportedStructRoutine:TCompilerIrImportedStructRoutine(symbol:TSymbol, useSyntax:TSyntaxNode)
		If Not symbol Or Not symbol.isImported Or symbol.kind <> SYMBOL_ROUTINE Or Not symbol.containingScope Or Not symbol.containingScope.owner Then Return Null
		Local known:TCompilerIrImportedStructRoutine = TCompilerIrImportedStructRoutine(importedStructRoutinesBySymbol.ValueForKey(symbol))
		If known Then Return known
		Local owner:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsBySymbol.ValueForKey(symbol.containingScope.owner))
		If Not owner Then owner = EnsureImportedStruct(symbol.containingScope.owner)
		If Not owner Then Return Null
		If symbol.genericArity <> 0 Or Not symbol.externalName.length Then
			AddUnsupported("BMXC1199", TBccMessages.IrLoweringImportedStructRoutineAbiIdentityMissing(symbol.QualifiedName()), useSyntax)
			Return Null
		End If
		If Not IsSupportedReturnType(symbol.declaredType) Then
			AddUnsupported("BMXC1199", TBccMessages.IrLoweringImportedStructRoutineReturnTypeUnsupported(TypeName(symbol.declaredType)), useSyntax)
			Return Null
		End If
		For Local parameter:TSemanticParameter = EachIn symbol.parameters
			If Not parameter Or Not IsSupportedAbiParameterType(parameter.semanticType) Then
				AddUnsupported("BMXC1199", TBccMessages.IrLoweringImportedStructRoutineParameterTypeUnsupported(), useSyntax)
				Return Null
			End If
			If Not IsSupportedParameterMode(parameter) Then
				AddUnsupported("BMXC1199", TBccMessages.IrLoweringImportedStructRoutineParameterModeUnsupported(), useSyntax)
				Return Null
			End If
		Next
		Local routine:TCompilerIrImportedStructRoutine = New TCompilerIrImportedStructRoutine
		routine.routineId = "isr" + nextImportedStructRoutineId
		nextImportedStructRoutineId :+ 1
		routine.name = symbol.name
		routine.abiName = symbol.externalName
		routine.returnType = TypeName(symbol.declaredType)
		Local callableReturn:TCallableSemanticType = TCallableSemanticType(symbol.declaredType)
		If callableReturn Then
			routine.callableReturnType = TypeName(callableReturn.returnType)
			routine.callableReturnParameters = CallableParameters(callableReturn)
			routine.callableReturnCallingConvention = callableReturn.callingConvention
		End If
		routine.callingConvention = symbol.callingConvention
		routine.isMethod = symbol.interfaceRecord And symbol.interfaceRecord.kind = INTERFACE_RECORD_METHOD
		routine.isConstructor = routine.isMethod And symbol.name.ToLower() = "new"
		If routine.isMethod Then routine.implementationAbiName = "_" + routine.abiName
		If routine.isConstructor Then routine.objectNewAbiName = routine.abiName + "_ObjectNew"
		routine.source = SourceForSymbol(symbol)
		routine.metadata = MetadataOf(symbol)
		routine.parameters = New TCompilerIrParameter[symbol.parameters.length]
		For Local index:Int = 0 Until symbol.parameters.length
			Local sourceParameter:TSemanticParameter = symbol.parameters[index]
			Local parameter:TCompilerIrParameter = New TCompilerIrParameter
			parameter.symbolId = "isp" + index
			If sourceParameter.symbol Then parameter.name = sourceParameter.symbol.name Else parameter.name = "arg" + index
			parameter.semanticType = TypeName(sourceParameter.semanticType)
			parameter.passingMode = sourceParameter.passingMode
			PopulateParameterDefault(parameter, sourceParameter)
			PopulateParameterShape(parameter, sourceParameter.semanticType)
			routine.parameters[index] = parameter
		Next
		importedStructRoutinesBySymbol.Insert(symbol, routine)
		owner.routines :+ [routine]
		Return routine
	End Method

	Method IsManagedReferenceType:Int(semanticType:TSemanticType)
		If TClosureSemanticType(semanticType) Then Return True
		If IsStringType(semanticType) Or IsArrayType(semanticType) Then Return True
		Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
		If named And named.symbol And named.symbol.kind = SYMBOL_INTERFACE And named.symbol.isExternal Then Return False
		If named And named.symbol Then Return named.symbol.kind = SYMBOL_TYPE Or named.symbol.kind = SYMBOL_INTERFACE
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(semanticType)
		Return builtin And builtin.name.ToLower() = "object"
	End Method

	Method IsExternInterfaceType:Int(semanticType:TSemanticType)
		Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
		If named And named.symbol And named.symbol.kind = SYMBOL_INTERFACE Then Return named.symbol.isExternal
		Local irInterface:TCompilerIrInterface = InterfaceForType(semanticType)
		Return irInterface And irInterface.isExternInterface
	End Method

	Method IsManagedValueType:Int(semanticType:TSemanticType)
		If IsManagedReferenceType(semanticType) Then Return True
		Local irStruct:TCompilerIrStruct = StructForType(semanticType)
		If irStruct Then Return irStruct.containsManagedReferences
		Local importedStruct:TCompilerIrImportedStruct = ImportedStructForType(semanticType)
		Return importedStruct And importedStruct.containsManagedReferences
	End Method

	Method IsObjectReferenceType:Int(semanticType:TSemanticType)
		' String and arrays have dedicated runtime representations and typed IR.
		' Their interface symbols are nominal Types in the core snapshot, but
		' asking for an imported object layout here would incorrectly construct
		' virtual slots for their direct runtime-function methods.
		If IsStringType(semanticType) Or IsArrayType(semanticType) Then Return False
		Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
		If named And named.symbol And named.symbol.kind = SYMBOL_INTERFACE And named.symbol.isExternal Then Return False
		If ImportedClassForType(semanticType) Then Return True
		If InterfaceForType(semanticType) Then Return True
		If named And named.symbol Then
			If classesBySymbol.Contains(named.symbol) Then Return True
			If named.symbol.kind = SYMBOL_INTERFACE Then Return EnsureInterfaceShell(named.symbol) <> Null
		End If
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(semanticType)
		Return builtin And builtin.name.ToLower() = "object"
	End Method

	Function IsBuiltinObjectType:Int(semanticType:TSemanticType)
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(semanticType)
		Return builtin And builtin.name.ToLower() = "object"
	End Function

	Method InterfaceForType:TCompilerIrInterface(semanticType:TSemanticType)
		Local genericInterface:TCompilerIrInterface = TCompilerIrInterface(genericInterfacesByTypeName.ValueForKey(TypeName(semanticType).ToLower()))
		If genericInterface Then Return genericInterface
		Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
		If named And named.symbol And named.symbol.kind = SYMBOL_INTERFACE Then Return EnsureInterfaceShell(named.symbol)
		Return Null
	End Method

	Method ImportedClassForType:TCompilerIrImportedClass(semanticType:TSemanticType)
		Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
		If named Then
			Local genericClass:TCompilerIrImportedClass = TCompilerIrImportedClass(genericClassesByTypeName.ValueForKey(TypeName(semanticType).ToLower()))
			If genericClass Then Return genericClass
		End If
		If named And named.symbol And named.symbol.kind = SYMBOL_TYPE And named.symbol.isImported Then Return EnsureImportedClass(named.symbol)
		Return Null
	End Method

	Method SourceClassImportedSlot:TCompilerIrClassFunctionSlot(irClass:TCompilerIrClass, importedMethod:TCompilerIrImportedMethod)
		If Not irClass Or Not importedMethod Then Return Null
		For Local slot:TCompilerIrClassFunctionSlot = EachIn irClass.functionSlots
			If slot.slotName = importedMethod.slotName Then Return slot
		Next
		Return Null
	End Method

	Method GenericImportedBaseForType:TCompilerIrImportedClass(semanticType:TSemanticType, methodOwner:TSymbol)
		If Not methodOwner Then Return Null
		Local declaringType:TNamedSemanticType = TCompilerGenericInheritance.ConstructedOwnerType(semanticType, methodOwner, analysis.model)
		If declaringType And declaringType.typeArguments.length Then
			Local specialized:TCompilerIrImportedClass = TCompilerIrImportedClass(genericClassesByTypeName.ValueForKey(TypeName(declaringType).ToLower()))
			If specialized Then Return specialized
		End If
		Local sourceBase:TCompilerIrImportedClass = GenericImportedBaseForClass(ClassForType(semanticType), methodOwner)
		If sourceBase Then Return sourceBase
		Return GenericImportedBaseForImportedClass(ImportedClassForType(semanticType), methodOwner)
	End Method

	Method GenericImportedBaseForClass:TCompilerIrImportedClass(irClass:TCompilerIrClass, methodOwner:TSymbol)
		If Not irClass Or Not methodOwner Then Return Null
		If irClass.baseImportedClassId.length Then
			Local importedBase:TCompilerIrImportedClass = ImportedClassById(irClass.baseImportedClassId)
			While importedBase
				If ImportedSpecializationMatchesOwner(importedBase, methodOwner) Then Return importedBase
				If Not importedBase.baseImportedClassId.length Then Exit
				importedBase = ImportedClassById(importedBase.baseImportedClassId)
			Wend
		End If
		If irClass.baseClassId.length Then Return GenericImportedBaseForClass(ClassById(irClass.baseClassId), methodOwner)
		Return Null
	End Method

	Method GenericImportedBaseForImportedClass:TCompilerIrImportedClass(importedClass:TCompilerIrImportedClass, methodOwner:TSymbol)
		If Not importedClass Or Not methodOwner Then Return Null
		While importedClass
			If ImportedSpecializationMatchesOwner(importedClass, methodOwner) Then Return importedClass
			If Not importedClass.baseImportedClassId.length Then Exit
			importedClass = ImportedClassById(importedClass.baseImportedClassId)
		Wend
		Return Null
	End Method

	Function ImportedSpecializationMatchesOwner:Int(importedClass:TCompilerIrImportedClass, owner:TSymbol)
		If Not importedClass Or Not importedClass.isGenericSpecialization Or Not owner Then Return False
		If importedClass.name.ToLower() <> owner.name.ToLower() Then Return False
		If importedClass.originModule.length And owner.originModule.length Then Return importedClass.originModule.ToLower() = owner.originModule.ToLower()
		Return True
	End Function

	Method EnsureImportedClass:TCompilerIrImportedClass(symbol:TSymbol)
		If Not symbol Or symbol.kind <> SYMBOL_TYPE Or Not symbol.isImported Then Return Null
		Local known:TCompilerIrImportedClass = TCompilerIrImportedClass(importedClassesBySymbol.ValueForKey(symbol))
		If known Then
			RefreshImportedClassBaseSlots(known)
			Return known
		End If
		If symbol.genericArity <> 0 Then
			AddUnsupported("BMXC1168", TBccMessages.IrLoweringGenericImportedTypeRequiresSpecialization(symbol.QualifiedName()), symbol.declaration)
			Return Null
		End If
		If Not symbol.externalName.length Then
			AddUnsupported("BMXC1169", TBccMessages.IrLoweringImportedTypeClassAbiNameMissing(symbol.QualifiedName()), symbol.declaration)
			Return Null
		End If
		If TCompilerAbiNamer.Sanitize(symbol.externalName) <> symbol.externalName Then
			AddUnsupported("BMXC1170", TBccMessages.IrLoweringImportedTypeAbiNameRequiresLinkerRepresentation(symbol.externalName), symbol.declaration)
			Return Null
		End If
		Local existing:TCompilerIrImportedClass = TCompilerIrImportedClass(importedClassesByAbiName.ValueForKey(symbol.externalName.ToLower()))
		If existing Then
			importedClassesBySymbol.Insert(symbol, existing)
			Return existing
		End If
		' Publish the nominal shell before traversing its base and member types.
		' Imported layouts can refer back to the class being completed through a
		' base member or routine signature; delaying interning until afterwards
		' creates two class ids for one ABI identity.
		Local importedClass:TCompilerIrImportedClass = New TCompilerIrImportedClass
		importedClass.importedClassId = "icls" + nextImportedClassId
		nextImportedClassId :+ 1
		importedClass.name = symbol.name
		importedClass.semanticType = TypeName(symbol.declaredType)
		importedClass.abiName = symbol.externalName
		importedClass.originModule = symbol.originModule
		importedClass.isAbstract = analysis.model.IsAbstractType(symbol)
		importedClass.source = SourceForSymbol(symbol)
		importedClass.metadata = MetadataOf(symbol)
		importedClassesBySymbol.Insert(symbol, importedClass)
		importedClassesByAbiName.Insert(symbol.externalName.ToLower(), importedClass)
		result.importedClasses :+ [importedClass]
		Local importedBaseClass:TCompilerIrImportedClass
		Local importedBaseType:TSemanticType = ExplicitBaseType(symbol)
		If importedBaseType Then
			Local namedBase:TNamedSemanticType = TNamedSemanticType(importedBaseType)
			If namedBase And namedBase.symbol And namedBase.symbol.kind = SYMBOL_TYPE And namedBase.symbol.isImported Then
				importedBaseClass = ImportedClassForType(importedBaseType)
				' A consumer can encounter a derived imported Type before anything has
				' required its base Type.  Build the base ABI now so inherited virtual
				' slots are present in the derived descriptor regardless of source-use
				' order.  The derived shell is already interned above, so recursive
				' references remain safe.
				If Not importedBaseClass Then importedBaseClass = EnsureImportedClass(namedBase.symbol)
			End If
		End If
		If importedBaseClass Then importedClass.baseImportedClassId = importedBaseClass.importedClassId
		If importedBaseClass Then importedClass.hasManagedFields = importedBaseClass.hasManagedFields
		If importedBaseClass Then
			For Local inheritedField:TCompilerIrImportedField = EachIn importedBaseClass.fields
				importedClass.fields :+ [inheritedField]
			Next
			For Local inheritedSlot:TCompilerIrClassFunctionSlot = EachIn importedBaseClass.functionSlots
				importedClass.functionSlots :+ [CloneClassSlot(inheritedSlot)]
			Next
			importedClass.destructorFunctionId = importedBaseClass.destructorFunctionId
			importedClass.toStringFunctionId = importedBaseClass.toStringFunctionId
			importedClass.compareFunctionId = importedBaseClass.compareFunctionId
			importedClass.sendMessageFunctionId = importedBaseClass.sendMessageFunctionId
			importedClass.hashCodeFunctionId = importedBaseClass.hashCodeFunctionId
			importedClass.equalsFunctionId = importedBaseClass.equalsFunctionId
		End If
		If symbol.memberScope Then
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If member And member.kind = SYMBOL_FIELD Then
					' The field can be omitted from consumer-owned IR when its generic
					' specialization is not otherwise needed, but it still determines
					' whether the dependency-owned object must use traced allocation.
					If IsManagedValueType(member.declaredType) Then importedClass.hasManagedFields = True
					' An ordinary imported Type's header already owns its complete C
					' layout.  Do not make every consumer recreate specializations
					' mentioned only by unused fields; a real member access causes the
					' planner to add the canonical specialization before ImportedField
					' is reached.
					Local namedFieldType:TNamedSemanticType = TNamedSemanticType(member.declaredType)
					If namedFieldType And namedFieldType.symbol And namedFieldType.symbol.genericArity And namedFieldType.typeArguments.length Then
						Local plannedGenericFieldClass:TCompilerIrImportedClass = TCompilerIrImportedClass(genericClassesByTypeName.ValueForKey(TypeName(member.declaredType).ToLower()))
						Local plannedGenericFieldStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(genericStructsByTypeName.ValueForKey(TypeName(member.declaredType).ToLower()))
						Local plannedGenericFieldInterface:TCompilerIrInterface = TCompilerIrInterface(genericInterfacesByTypeName.ValueForKey(TypeName(member.declaredType).ToLower()))
						If Not plannedGenericFieldClass And Not plannedGenericFieldStruct And Not plannedGenericFieldInterface Then Continue
					End If
					ImportedField(member, member.declaration)
				Else If member And member.kind = SYMBOL_ROUTINE Then
					' Visibility restricts calls in the binder. Even a private Type
					' function occupies a slot in the producer's class descriptor.
					EnsureImportedClassRoutineSlot(symbol, importedClass, member)
				End If
			Next
		End If
		Return importedClass
	End Method

	Method RefreshImportedClassBaseSlots(importedClass:TCompilerIrImportedClass)
		If Not importedClass Or Not importedClass.baseImportedClassId.length Then Return
		Local importedBase:TCompilerIrImportedClass = ImportedClassById(importedClass.baseImportedClassId)
		' A lazily completed ancestor can itself have inherited an incomplete slot
		' prefix.  Repair the chain base-first before using it as this Type's ABI.
		If importedBase Then RefreshImportedClassBaseSlots(importedBase)
		If Not importedBase Or Not importedBase.functionSlots.length Then Return
		Local merged:TCompilerIrClassFunctionSlot[] = New TCompilerIrClassFunctionSlot[0]
		For Local inheritedSlot:TCompilerIrClassFunctionSlot = EachIn importedBase.functionSlots
			merged :+ [CloneClassSlot(inheritedSlot)]
		Next
		For Local slot:TCompilerIrClassFunctionSlot = EachIn importedClass.functionSlots
			' Slots already inherited from this base are represented by the freshly
			' cloned prefix.  Retain only declarations owned by the derived Type,
			' replacing an overridden base key at its stable ABI index.
			If slot.declaringImportedClassId <> importedClass.importedClassId And ..
					slot.receiverImportedClassId <> importedClass.importedClassId Then Continue
			Local replaced:Int
			For Local index:Int = 0 Until merged.length
				If merged[index].dispatchKey = slot.dispatchKey Then
					merged[index] = slot
					replaced = True
					Exit
				End If
			Next
			If Not replaced Then merged :+ [slot]
		Next
		importedClass.functionSlots = merged
	End Method

	Method RefreshImportedClassLayouts()
		' Some derived imported Types are discovered only as return or field Types.
		' Their bases may be completed later without another use that calls
		' EnsureImportedClass for the derived symbol.  Finalize every imported
		' descriptor after body lowering so emission never observes a stale empty
		' or partial inherited prefix.
		For Local importedClass:TCompilerIrImportedClass = EachIn result.importedClasses
			RefreshImportedClassBaseSlots(importedClass)
		Next
	End Method

	Method EnsureImportedClassRoutineSlot(ownerSymbol:TSymbol, importedClass:TCompilerIrImportedClass, symbol:TSymbol)
		If Not ownerSymbol Or Not importedClass Or Not symbol Or Not symbol.interfaceRecord Then Return
		' Canonical generic methods are direct specialization functions and do
		' not occupy the ordinary virtual table.
		If symbol.genericArity Then Return
		Local recordKind:Int = symbol.interfaceRecord.kind
		If recordKind <> INTERFACE_RECORD_METHOD And recordKind <> INTERFACE_RECORD_TYPE_FUNCTION Then Return
		Local lowerName:String = symbol.name.ToLower()
		If lowerName = "new" Then Return
		Local objectSlotKind:Int = ObjectSlotKind(symbol)
		If lowerName = "delete" Or objectSlotKind <> IR_OBJECT_SLOT_NONE Then
			Local fixedMethod:TCompilerIrImportedMethod = ImportedMethod(symbol, symbol.declaration)
			If Not fixedMethod Then Return
			If lowerName = "delete" Then
				importedClass.destructorFunctionId = fixedMethod.methodId
			Else
				SetImportedObjectSlotFunction(importedClass, objectSlotKind, fixedMethod.methodId)
			End If
			Return
		End If
		Local functionId:String
		Local abiName:String
		Local isMethod:Int = recordKind = INTERFACE_RECORD_METHOD
		Local parameters:TCompilerIrParameter[]
		Local importedMethodRecord:TCompilerIrImportedMethod
		If isMethod Then
			importedMethodRecord = ImportedMethod(symbol, symbol.declaration)
			If Not importedMethodRecord Then Return
			functionId = importedMethodRecord.methodId
			abiName = importedMethodRecord.abiName
			parameters = importedMethodRecord.parameters
		Else
			Local externalFunction:TCompilerIrExternalFunction = ExternalFunction(symbol, symbol.declaration)
			If Not externalFunction Then Return
			functionId = externalFunction.functionId
			abiName = externalFunction.abiName
			parameters = externalFunction.parameters
		End If
		Local slot:TCompilerIrClassFunctionSlot
		Local dispatchKey:String = ImportedRoutineSlotName(symbol, ownerSymbol, isMethod)
		If isMethod And importedClass.baseImportedClassId.length Then
			Local inheritance:TTypeInheritanceInfo = analysis.model.InheritanceInfo(ownerSymbol)
			Local baseSymbol:TSymbol
			Local baseType:TSemanticType
			If inheritance Then
				For Local edge:TInheritanceEdge = EachIn inheritance.baseEdges
					Local namedBase:TNamedSemanticType = TNamedSemanticType(edge.semanticType)
					If namedBase And namedBase.symbol And namedBase.symbol.kind = SYMBOL_TYPE Then baseSymbol = namedBase.symbol; baseType = edge.semanticType; Exit
				Next
			End If
			If baseSymbol Then
				Local validator:TInheritanceValidator = New TInheritanceValidator
				validator.model = analysis.model
				Local overridden:TSymbol = validator.OverriddenRoutine(symbol, baseType, 0)
				If overridden Then slot = TCompilerIrClassFunctionSlot(slotsByRoutineSymbol.ValueForKey(overridden))
				If overridden And Not slot Then
					Local importedBase:TCompilerIrImportedClass = ImportedClassById(importedClass.baseImportedClassId)
					Local importedOverride:TCompilerIrImportedMethod = GenericImportedMethod(importedBase, symbol)
					If importedOverride Then
						For Local importedSlot:TCompilerIrClassFunctionSlot = EachIn importedBase.functionSlots
							If importedSlot.slotName = importedOverride.slotName Then slot = importedSlot; Exit
						Next
					End If
				End If
			End If
		Else If Not isMethod Then
			For Local inheritedIndex:Int = 0 Until importedClass.functionSlots.length
				Local inheritedSlot:TCompilerIrClassFunctionSlot = importedClass.functionSlots[inheritedIndex]
				If Not inheritedSlot.isMethod And inheritedSlot.dispatchKey = dispatchKey Then
					slot = CloneClassSlot(inheritedSlot)
					importedClass.functionSlots[inheritedIndex] = slot
					Exit
				End If
			Next
		End If
		If slot Then
			If isMethod Then
				slot = CloneClassSlot(slot)
				For Local index:Int = 0 Until importedClass.functionSlots.length
					If importedClass.functionSlots[index].slotId = slot.slotId Then importedClass.functionSlots[index] = slot; Exit
				Next
			End If
		Else
			slot = New TCompilerIrClassFunctionSlot
			' Imported base layouts may be completed after this class is discovered.
			' A temporary array position can collide with an ancestor's slot ID
			' when that prefix is inserted. Keep identity independent of layout.
			slot.slotId = "icfs" + nextImportedSlotId
			nextImportedSlotId :+ 1
			slot.dispatchKey = dispatchKey
			slot.declaringImportedClassId = importedClass.importedClassId
			slot.slotName = dispatchKey
			importedClass.functionSlots :+ [slot]
		End If
		If Not slot.dispatchKey.length Then slot.dispatchKey = dispatchKey
		slot.functionId = functionId
		slot.name = symbol.name
		slot.abiName = abiName
		slot.returnType = TypeName(symbol.declaredType)
		Local callableReturn:TCallableSemanticType = TCallableSemanticType(symbol.declaredType)
		If callableReturn Then
			slot.callableReturnType = TypeName(callableReturn.returnType)
			slot.callableReturnParameters = CallableParameters(callableReturn)
			slot.callableReturnCallingConvention = callableReturn.callingConvention
		End If
		slot.callingConvention = symbol.callingConvention
		slot.parameters = parameters
		slot.isMethod = isMethod
		slot.isAbstract = symbol.isAbstract
		If importedMethodRecord Then importedMethodRecord.slotName = slot.slotName
		If isMethod Then
			slot.receiverClassId = ""
			slot.receiverImportedClassId = importedClass.importedClassId
		End If
		slotsByRoutineSymbol.Insert(symbol, slot)
	End Method

	Function SetImportedObjectSlotFunction(importedClass:TCompilerIrImportedClass, slotKind:Int, functionId:String)
		If Not importedClass Then Return
		Select slotKind
			Case IR_OBJECT_SLOT_TO_STRING
				importedClass.toStringFunctionId = functionId
			Case IR_OBJECT_SLOT_COMPARE
				importedClass.compareFunctionId = functionId
			Case IR_OBJECT_SLOT_SEND_MESSAGE
				importedClass.sendMessageFunctionId = functionId
			Case IR_OBJECT_SLOT_HASH_CODE
				importedClass.hashCodeFunctionId = functionId
			Case IR_OBJECT_SLOT_EQUALS
				importedClass.equalsFunctionId = functionId
		End Select
	End Function

	Function ImportedRoutineSlotName:String(symbol:TSymbol, owner:TSymbol, isMethod:Int)
		If isMethod Then Return ImportedMethodSlotName(symbol, owner)
		If Not symbol Or Not owner Or Not symbol.externalName.length Or Not owner.externalName.length Then Return ""
		Local prefix:String = owner.externalName + "_"
		Local suffix:String
		If symbol.externalName.StartsWith(prefix) Then suffix = symbol.externalName[prefix.length..]
		If Not suffix.length Then Return ""
		Local slotName:String = "f_" + suffix
		If TCompilerAbiNamer.Sanitize(slotName) <> slotName Then Return ""
		Return slotName
	End Function

	Method ImportedClassById:TCompilerIrImportedClass(importedClassId:String)
		For Local importedClass:TCompilerIrImportedClass = EachIn result.importedClasses
			If importedClass.importedClassId = importedClassId Then Return importedClass
		Next
		Return Null
	End Method

	Method InterfaceById:TCompilerIrInterface(interfaceId:String)
		For Local irInterface:TCompilerIrInterface = EachIn result.interfaces
			If irInterface.interfaceId = interfaceId Then Return irInterface
		Next
		Return Null
	End Method

	Function IsInterfaceRootType:Int(semanticType:TSemanticType)
		Local name:String = TypeName(semanticType).ToLower()
		Return name = "object" Or name = "null"
	End Function

	Method ClassForType:TCompilerIrClass(semanticType:TSemanticType)
		Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
		If named And named.symbol Then Return TCompilerIrClass(classesBySymbol.ValueForKey(named.symbol))
		Return Null
	End Method

	Method EnumForType:TCompilerIrEnum(semanticType:TSemanticType)
		Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
		If named And named.symbol Then
			Local irEnum:TCompilerIrEnum = TCompilerIrEnum(enumsBySymbol.ValueForKey(named.symbol))
			If Not irEnum And named.symbol.isImported Then irEnum = EnsureImportedEnum(named.symbol)
			Return irEnum
		End If
		Return Null
	End Method

	Method ExplicitBaseSymbol:TSymbol(symbol:TSymbol)
		Local named:TNamedSemanticType = TNamedSemanticType(ExplicitBaseType(symbol))
		If named Then Return named.symbol
		Return Null
	End Method

	Method ExplicitBaseType:TSemanticType(symbol:TSymbol)
		If Not symbol Then Return Null
		Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(symbol.declaration)
		' Source Types distinguish an omitted Extends clause from an explicit
		' base. The inheritance model also contains their implicit Object edge,
		' which is runtime background rather than an ordinary imported layout.
		If Not symbol.isImported Then
			If Not declaration Or Not declaration.header Or Not declaration.header.extendsTypes.length Then Return Null
		Else If declaration And declaration.header And Not declaration.header.extendsTypes.length Then
			Return Null
		End If
		' Imported interface declarations normally retain their compact Extends
		' syntax. Prefer its resolved type directly: a consumer may not have built
		' a full inheritance-info entry for every transitive imported Type, while
		' the published declaration still carries the authoritative base.
		If declaration And declaration.header And declaration.header.extendsTypes.length Then
			Local declaredBase:TSemanticType = analysis.model.TypeOf(declaration.header.extendsTypes[0])
			If declaredBase Then Return declaredBase
		End If
		' Compact imported records do not always retain a declaration header.
		' Their validated inheritance edge remains the authoritative explicit
		' base relationship.
		Local info:TTypeInheritanceInfo = analysis.model.InheritanceInfo(symbol)
		If Not info Or Not info.baseEdges.length Then Return Null
		Return info.baseEdges[0].semanticType
	End Method

	Method IsSupportedArrayElementType:Int(semanticType:TSemanticType)
		Local callable:TCallableSemanticType = TCallableSemanticType(semanticType)
		If callable Then Return IsSupportedCallableType(callable)
		Local closure:TClosureSemanticType = TClosureSemanticType(semanticType)
		If closure Then Return IsSupportedClosureType(closure)
		If TPointerSemanticType(semanticType) Then Return IsSupportedPointerElementType(TPointerSemanticType(semanticType).elementType)
		If TArraySemanticType(semanticType) Then Return TArraySemanticType(semanticType).rank > 0 And IsSupportedArrayElementType(TArraySemanticType(semanticType).elementType)
		If EnumForType(semanticType) Then Return True
		If StructForType(semanticType) Or ImportedStructForType(semanticType) Then Return True
		If IsObjectReferenceType(semanticType) Then Return True
		If IsStringType(semanticType) Then Return True
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(semanticType)
		If Not builtin Then Return False
		Select builtin.name.ToLower()
			Case "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t", "wparam", "lparam", "float", "double", "float64" Return True
		End Select
		Return False
	End Method

	Method ArrayElementEncoding:String(semanticType:TSemanticType)
		If TCallableSemanticType(semanticType) Then Return "("
		Local closure:TClosureSemanticType = TClosureSemanticType(semanticType)
		If closure And closure.signature Then
			Local result:String = "!("
			For Local index:Int = 0 Until closure.signature.parameterTypes.length
				If index Then result :+ ","
				If index < closure.signature.parameterModes.length And closure.signature.parameterModes[index] = PARAMETER_PASS_VAR Then result :+ "&"
				Local parameterEncoding:String = ArrayElementEncoding(closure.signature.parameterTypes[index])
				If Not parameterEncoding.length Then Return ""
				result :+ parameterEncoding
			Next
			result :+ ")"
			If closure.signature.returnType And Not IsVoidType(closure.signature.returnType) Then
				Local returnEncoding:String = ArrayElementEncoding(closure.signature.returnType)
				If Not returnEncoding.length Then Return ""
				result :+ returnEncoding
			End If
			Return result
		End If
		Local pointerType:TPointerSemanticType = TPointerSemanticType(semanticType)
		If pointerType Then Return "*" + ArrayElementEncoding(pointerType.elementType)
		Local arrayType:TArraySemanticType = TArraySemanticType(semanticType)
		If arrayType Then
			Local brackets:String = "["
			For Local index:Int = 1 Until arrayType.rank
				brackets :+ ","
			Next
			Return brackets + "]" + ArrayElementEncoding(arrayType.elementType)
		End If
		Local irEnum:TCompilerIrEnum = EnumForType(semanticType)
		If irEnum Then Return "/" + irEnum.name
		Local irStruct:TCompilerIrStruct = StructForType(semanticType)
		If irStruct Then Return "@" + irStruct.name
		Local importedStruct:TCompilerIrImportedStruct = ImportedStructForType(semanticType)
		If importedStruct Then Return "@" + importedStruct.name
		If IsObjectReferenceType(semanticType) Then
			Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
			If named And named.symbol Then Return ":" + named.symbol.name
			Return ":Object"
		End If
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(semanticType)
		If Not builtin Then Return ""
		Select builtin.name.ToLower()
			Case "byte" Return "b"
			Case "short" Return "s"
			Case "int" Return "i"
			Case "uint" Return "u"
			Case "long" Return "l"
			Case "ulong" Return "y"
			Case "longint" Return "v"
			Case "ulongint" Return "e"
			Case "size_t" Return "t"
			Case "wparam" Return "w"
			Case "lparam" Return "x"
			Case "float" Return "f"
			Case "double" Return "d"
			Case "float64" Return "h"
			Case "string" Return "$"
		End Select
		Return ""
	End Method

	Method IsSupportedPointerElementType:Int(semanticType:TSemanticType)
		If TPointerSemanticType(semanticType) Then Return IsSupportedPointerElementType(TPointerSemanticType(semanticType).elementType)
		Local named:TNamedSemanticType = TNamedSemanticType(semanticType)
		If named And named.symbol And named.symbol.kind = SYMBOL_INTERFACE Then
			Local nativeInterface:TCompilerIrInterface = EnsureInterfaceShell(named.symbol)
			Return nativeInterface And nativeInterface.isExternInterface
		End If
		If named And named.symbol And named.symbol.kind = SYMBOL_STRUCT Then
			If Not named.symbol.isImported Then Return StructForType(semanticType) <> Null
			' A pointer needs the imported Struct identity, not its completed value
			' layout. During a self- or mutually-pointer-recursive layout the record
			' is already registered, so do not re-enter EnsureImportedStruct and
			' mistake the indirection for a forbidden by-value cycle.
			If importedStructsBySymbol.Contains(named.symbol) Then Return True
			Return EnsureImportedStruct(named.symbol) <> Null
		End If
		If EnumForType(semanticType) Then Return True
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(semanticType)
		If Not builtin Then Return False
		If builtin.name.ToLower() = "void" Then Return True
		Return IsSupportedValueType(semanticType)
	End Method

	Function IsPointerType:Int(semanticType:TSemanticType)
		Return TPointerSemanticType(semanticType) <> Null
	End Function

	Function IsStringType:Int(semanticType:TSemanticType)
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(semanticType)
		Return builtin And builtin.name.ToLower() = "string"
	End Function

	Function IsArrayType:Int(semanticType:TSemanticType)
		Return TArraySemanticType(semanticType) <> Null
	End Function

	Function StorageName:String(symbol:TSymbol)
		If Not symbol Then Return "unknown"
		Select symbol.kind
			Case SYMBOL_GLOBAL Return "global"
			Case SYMBOL_CONST Return "constant"
			Case SYMBOL_PARAMETER Return "parameter"
		End Select
		Return "local"
	End Function
End Type
