' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "ir_lowering_context.bmx"

Type TCompilerIrLayoutLowerer Extends TCompilerIrLoweringContext Abstract
	Method ResolveGenericInterfaceRuntimeParents()
		If Not genericPlan Then Return
		For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
			If Not unit Or Not unit.ir Or Not unit.ir.isInterface Then Continue
			Local genericInterface:TCompilerIrInterface = TCompilerIrInterface(importedBySpecialization.ValueForKey(unit.specialization))
			If Not genericInterface Then Continue
			For Local parentReference:TTemplateTypeReference = EachIn unit.ir.inheritedRuntimeInterfaces
				If Not parentReference Or Not parentReference.runtimeAbiName.length Then Continue
				Local parentInterface:TCompilerIrInterface = EnsureImportedRuntimeInterface(parentReference.runtimeAbiName)
				If Not parentInterface Then
					AddUnsupported("BMXC1161", TBccMessages.IrLoweringGenericInterfaceInheritanceRequiresOrdinaryAbi(parentReference.runtimeAbiName), Null)
					Continue
				End If
				Local duplicate:Int
				For Local parentId:String = EachIn genericInterface.baseInterfaceIds
					If parentId = parentInterface.interfaceId Then duplicate = True; Exit
				Next
				If Not duplicate Then genericInterface.baseInterfaceIds :+ [parentInterface.interfaceId]
			Next
		Next
	End Method

	Method GenericTemplateOwnsDataItem:Int(item:TDataItem, scope:TScope)
		If Not item Or Not item.syntax Or Not scope Then Return False
		Local itemStart:Int = item.syntax.span.start
		For Local symbol:TSymbol = EachIn scope.declaredSymbols
			If Not symbol Then Continue
			If symbol.genericArity And symbol.declaration Then
				Local declarationStart:Int = symbol.declaration.span.start
				Local declarationEnd:Int = declarationStart + symbol.declaration.span.length
				If itemStart >= declarationStart And itemStart < declarationEnd Then Return True
			End If
			If symbol.memberScope And GenericTemplateOwnsDataItem(item, symbol.memberScope) Then Return True
		Next
		Return False
	End Method

	Method CollectNativeHeaders()
		If Not result Or Not result.path.length Then Return
		Local rootDirectory:String = ExtractDir(result.path.Replace("\", "/"))
		For Local document:TSourceDocumentModel = EachIn documents
			If Not document Or Not document.tree Or Not document.tree.root Then Continue
			Local documentDirectory:String = ExtractDir(document.path.Replace("\", "/"))
			Local prefix:String = "../"
			If documentDirectory.StartsWith(rootDirectory + "/") Then
				prefix :+ documentDirectory[rootDirectory.length + 1..] + "/"
			End If
			CollectNativeHeadersFromNodes(document.tree.root.members, prefix)
		Next
	End Method

	Method CollectNativeHeadersFromNodes(nodes:TSyntaxNode[], prefix:String)
		For Local node:TSyntaxNode = EachIn nodes
			Local importSyntax:TImportDirectiveSyntax = TImportDirectiveSyntax(node)
			If importSyntax And importSyntax.isNativeImport Then
				Local lowerTarget:String = importSyntax.targetText.ToLower()
				' Wildcard imports tell bmk which native files participate in
				' the build; they are not valid C preprocessor include names.
				Local isConcreteHeader:Int = importSyntax.targetText.Find("*") < 0 And importSyntax.targetText.Find("?") < 0
				If isConcreteHeader And (lowerTarget.EndsWith(".h") Or lowerTarget.EndsWith(".hpp") Or lowerTarget.EndsWith(".hh") Or lowerTarget.EndsWith(".hxx")) Then
					Local headerPath:String = prefix + importSyntax.targetText.Replace("\", "/")
					Local found:Int
					For Local existing:String = EachIn result.nativeHeaders
						If existing = headerPath Then
							found = True
							Exit
						End If
					Next
					If Not found Then result.nativeHeaders :+ [headerPath]
				End If
				Continue
			End If
		Next
	End Method

	Method CollectIncbinRequests()
		If Not analysis Or Not analysis.syntaxTree Or Not analysis.syntaxTree.root Then Return
		Local ordinal:Int
		Local sourceUnitName:String = StripExt(StripDir(result.path))
		If options And options.sourceUnitPath.length Then sourceUnitName = SourceUnitIdentity(StripExt(options.sourceUnitPath))
		Local unitName:String = "_bb_main"
		If analysis.model And analysis.model.moduleName.length Then unitName = ModuleSourceUnitName(analysis.model.moduleName, sourceUnitName)
		If unitName.StartsWith("__") Then unitName = unitName[1..]
		If documents.length Then
			' Includes are part of the same compilation unit. Preserve the snapshot's
			' root-first, depth-first document order so the resource symbols match
			' bmk's aggregate Incbin packaging unit.
			For Local document:TSourceDocumentModel = EachIn documents
				If Not document Or Not document.tree Or Not document.tree.root Then Continue
				CollectIncbinRequestsFromNodes(document.tree.root.members, unitName, ordinal)
			Next
		Else
			CollectIncbinRequestsFromNodes(analysis.syntaxTree.root.members, unitName, ordinal)
		End If
	End Method

	Method CollectIncbinRequestsFromNodes(nodes:TSyntaxNode[], unitName:String, ordinal:Int Var)
		For Local node:TSyntaxNode = EachIn nodes
			Local raw:TRawStatementSyntax = TRawStatementSyntax(node)
			If raw And raw.tokens.length >= 1 And raw.tokens[0].text.ToLower() = "incbin" Then
				If raw.tokens.length < 2 Or raw.tokens[1].kind <> TOKEN_STRING_LITERAL Then
					AddUnsupported("BMXC1220", TBccMessages.IrLoweringIncbinRequiresQuotedResourcePath(), raw)
					Continue
				End If
				ordinal :+ 1
				Local request:TCompilerIrIncbin = New TCompilerIrIncbin
				request.path = TConstantEvaluator.DecodeString(raw.tokens[1].text, False)
				request.dataSymbol = "_ib" + unitName + "_" + ordinal + "_data"
				request.sizeSymbol = "_ib" + unitName + "_" + ordinal + "_size"
				request.source = SourceOf(raw)
				request.stringLiteralId = RegisterStringValue(request.path, request.source).literalId
				result.incbins :+ [request]
				Continue
			End If
		Next
	End Method

	Method BuildGenericSpecializationReferences()
		If Not genericPlan Then Return
		Local nextGenericId:Int
		Local nextGenericStructId:Int
		importedBySpecialization = New TMap
		' A class specialization referenced only by another specialization's ABI
		' has no implementation unit, but the application IR can still contain its
		' semantic type in the enclosing method signature.  Preserve the closed
		' type-to-ABI mapping without inventing fields, methods, constructors or a
		' runtime-registration dependency for that declaration-only reference.
		If genericPlan.registry Then
			For Local specialization:TGenericSpecializationNode = EachIn genericPlan.registry.nodes
				If Not specialization Or Not specialization.IsAbiReferenceOnly() Then Continue
				If Not specialization.artifact Or specialization.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_CLASS Then Continue
				Local importedClass:TCompilerIrImportedClass = New TCompilerIrImportedClass
				importedClass.importedClassId = "generic" + nextGenericId
				nextGenericId :+ 1
				importedClass.name = specialization.artifact.identity.qualifiedName
				importedClass.semanticType = GenericSemanticTypeName(specialization)
				importedClass.abiName = specialization.readableAbiName
				importedClass.originModule = specialization.artifact.identity.moduleName
				importedClass.isGenericSpecialization = True
				importedClass.specializationIdentity = specialization.identityDigest
				importedBySpecialization.Insert(specialization, importedClass)
				IndexGenericTypeName(genericClassesByTypeName, importedClass.semanticType, importedClass)
				importedClassesByAbiName.Insert(importedClass.abiName.ToLower(), importedClass)
				result.importedClasses :+ [importedClass]
			Next
		End If
		' Publish every executable generic class shell before completing any
		' specialization. Parameter and field-shape construction may import an
		' ordinary class whose virtual slots mention a later specialization.
		' A single create-and-complete pass made that valid ABI depend on unit
		' ordering and fell back to the open generic declaration.
		For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
			If Not unit Or Not unit.specialization Or Not unit.ir Then Continue
			If unit.ir.isRoutine Or unit.ir.isInterface Or unit.ir.isStruct Then Continue
			Local importedClass:TCompilerIrImportedClass = New TCompilerIrImportedClass
			importedClass.importedClassId = "generic" + nextGenericId
			nextGenericId :+ 1
			importedClass.name = unit.specialization.artifact.identity.qualifiedName
			importedClass.semanticType = GenericSemanticTypeName(unit.specialization)
			importedClass.abiName = unit.specialization.readableAbiName
			importedClass.originModule = unit.specialization.artifact.identity.moduleName
			importedClass.isGenericSpecialization = True
			importedClass.specializationIdentity = unit.specialization.identityDigest
			importedClass.generatedUnit = unit.specialization.generatedUnit
			importedClass.registerFunctionName = unit.specialization.readableAbiName + "_register"
			importedBySpecialization.Insert(unit.specialization, importedClass)
			IndexGenericTypeName(genericClassesByTypeName, importedClass.semanticType, importedClass)
			importedClassesByAbiName.Insert(importedClass.abiName.ToLower(), importedClass)
			result.importedClasses :+ [importedClass]
		Next
		For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
			If Not unit Or Not unit.specialization Then Continue
			If unit.ir And unit.ir.isRoutine Then
				Local genericRoutine:TCompilerGenericMethodIr = unit.ir.routine
				Local externalFunction:TCompilerIrExternalFunction = New TCompilerIrExternalFunction
				externalFunction.functionId = "ext" + nextExternalFunctionId
				nextExternalFunctionId :+ 1
				externalFunction.sourceName = genericRoutine.name
				externalFunction.abiName = genericRoutine.abiName
				externalFunction.originModule = unit.specialization.artifact.identity.moduleName
				Local returnShape:TCompilerIrParameter = New TCompilerIrParameter
				returnShape.symbolId = externalFunction.functionId + "_return"
				ConfigureGenericIrParameter(returnShape, genericRoutine.returnType)
				externalFunction.returnType = returnShape.semanticType
				externalFunction.callableReturnType = returnShape.callableReturnType
				externalFunction.callableReturnParameters = returnShape.callableParameters
				externalFunction.source = GenericIrSource(genericRoutine.source)
				externalFunction.isGenericSpecialization = True
				externalFunction.isGenericMethod = unit.specialization.artifact.isMethod
				externalFunction.isGenericStructMethod = externalFunction.isGenericMethod And genericRoutine.receiverIsStruct
				Local receiverParameterOffset:Int
				If externalFunction.isGenericMethod Then receiverParameterOffset = 1
				externalFunction.parameters = New TCompilerIrParameter[genericRoutine.parameters.length + receiverParameterOffset]
				If externalFunction.isGenericMethod Then
					Local receiverParameter:TCompilerIrParameter = New TCompilerIrParameter
					receiverParameter.symbolId = externalFunction.functionId + "_receiver"
					receiverParameter.name = "self"
					receiverParameter.semanticType = GenericIrTypeName(genericRoutine.receiverType)
					If externalFunction.isGenericStructMethod Then receiverParameter.passingMode = PARAMETER_PASS_VAR
					externalFunction.parameters[0] = receiverParameter
				End If
				For Local parameterIndex:Int = 0 Until genericRoutine.parameters.length
					Local sourceParameter:TGenericTemplateValueParameter = genericRoutine.parameters[parameterIndex]
					Local parameter:TCompilerIrParameter = New TCompilerIrParameter
					parameter.symbolId = externalFunction.functionId + "_parameter_" + parameterIndex
					parameter.name = sourceParameter.name
					parameter.passingMode = sourceParameter.passingMode
					ConfigureGenericIrParameter(parameter, sourceParameter.semanticType)
					externalFunction.parameters[parameterIndex + receiverParameterOffset] = parameter
				Next
				genericFunctionsBySpecialization.Insert(unit.specialization, externalFunction)
				result.externalFunctions :+ [externalFunction]
				result.genericInstances :+ [unit.specialization.identityDigest]
				Continue
			End If
			If unit.ir And unit.ir.isInterface Then
				Local irInterface:TCompilerIrInterface = New TCompilerIrInterface
				irInterface.interfaceId = "genericif" + nextInterfaceId
				nextInterfaceId :+ 1
				irInterface.name = unit.specialization.artifact.identity.qualifiedName
				irInterface.semanticType = GenericSemanticTypeName(unit.specialization)
				irInterface.abiName = unit.specialization.readableAbiName
				irInterface.methodsAbiName = unit.specialization.readableAbiName + "_methods"
				irInterface.originModule = unit.specialization.artifact.identity.moduleName
				irInterface.isImported = True
				interfaceMethodsByInterface.Insert(irInterface, New TMap)
				For Local genericMethod:TCompilerGenericMethodIr = EachIn unit.ir.methods
					Local interfaceMethod:TCompilerIrInterfaceMethod = New TCompilerIrInterfaceMethod
					interfaceMethod.slotId = genericMethod.slotName
					interfaceMethod.name = genericMethod.name
					interfaceMethod.declaringInterfaceId = irInterface.interfaceId
					interfaceMethod.abiName = genericMethod.abiName
					Local returnShape:TCompilerIrParameter = New TCompilerIrParameter
					returnShape.symbolId = irInterface.interfaceId + "_" + interfaceMethod.slotId + "_return"
					ConfigureGenericIrParameter(returnShape, genericMethod.returnType)
					interfaceMethod.returnType = returnShape.semanticType
					interfaceMethod.callableReturnType = returnShape.callableReturnType
					interfaceMethod.callableReturnParameters = returnShape.callableParameters
					interfaceMethod.source = GenericIrSource(genericMethod.source)
					interfaceMethod.parameters = New TCompilerIrParameter[genericMethod.parameters.length]
					For Local parameterIndex:Int = 0 Until genericMethod.parameters.length
						Local sourceParameter:TGenericTemplateValueParameter = genericMethod.parameters[parameterIndex]
						Local parameter:TCompilerIrParameter = New TCompilerIrParameter
						parameter.name = sourceParameter.name
						parameter.passingMode = sourceParameter.passingMode
						ConfigureGenericIrParameter(parameter, sourceParameter.semanticType)
						interfaceMethod.parameters[parameterIndex] = parameter
					Next
					irInterface.methods :+ [interfaceMethod]
				Next
				IndexGenericTypeName(genericInterfacesByTypeName, irInterface.semanticType, irInterface)
				interfacesByAbiName.Insert(irInterface.abiName.ToLower(), irInterface)
				importedBySpecialization.Insert(unit.specialization, irInterface)
				result.interfaces :+ [irInterface]
				result.genericInstances :+ [unit.specialization.identityDigest]
				Continue
			End If
			If unit.ir And unit.ir.isStruct Then
				Local importedStruct:TCompilerIrImportedStruct = New TCompilerIrImportedStruct
				importedStruct.importedStructId = "genericst" + nextGenericStructId
				nextGenericStructId :+ 1
				importedStruct.name = unit.specialization.artifact.identity.qualifiedName
				importedStruct.semanticType = GenericSemanticTypeName(unit.specialization)
				importedStruct.abiName = unit.specialization.readableAbiName
				importedStruct.elementInitializerAbiName = PublishedStructElementInitializerName(importedStruct.abiName)
				importedStruct.originModule = unit.specialization.artifact.identity.moduleName
				importedStruct.isGenericSpecialization = True
				importedStruct.specializationIdentity = unit.specialization.identityDigest
				importedStruct.generatedUnit = unit.specialization.generatedUnit
				importedStruct.registerFunctionName = unit.specialization.readableAbiName + "_register"
				importedBySpecialization.Insert(unit.specialization, importedStruct)
				BuildGenericStaticGlobals(unit, importedStruct.semanticType)
				For Local genericField:TCompilerGenericFieldIr = EachIn unit.ir.fields
					Local importedField:TCompilerIrImportedField = New TCompilerIrImportedField
					importedField.fieldId = importedStruct.importedStructId + "_field_" + importedStruct.fields.length
					importedField.declaringImportedStructId = importedStruct.importedStructId
					importedField.name = genericField.name
					importedField.abiName = genericField.abiName
					ConfigureGenericIrField(importedField, genericField.semanticType)
					importedField.source = GenericIrSource(genericField.source)
					importedStruct.fields :+ [importedField]
					If GenericTypeContainsDirectManagedReference(genericField.semanticType, unit.ir) Then importedStruct.containsManagedReferences = True
				Next
				For Local genericMethod:TCompilerGenericMethodIr = EachIn unit.ir.methods
					Local importedRoutine:TCompilerIrImportedStructRoutine = New TCompilerIrImportedStructRoutine
					importedRoutine.routineId = importedStruct.importedStructId + "_method_" + importedStruct.routines.length
					importedRoutine.name = genericMethod.name
					importedRoutine.abiName = genericMethod.abiName
					Local returnShape:TCompilerIrParameter = New TCompilerIrParameter
					returnShape.symbolId = importedRoutine.routineId + "_return"
					ConfigureGenericIrParameter(returnShape, genericMethod.returnType)
					importedRoutine.returnType = returnShape.semanticType
					importedRoutine.callableReturnType = returnShape.callableReturnType
					importedRoutine.callableReturnParameters = returnShape.callableParameters
					importedRoutine.isMethod = Not genericMethod.isStatic
					importedRoutine.source = GenericIrSource(genericMethod.source)
					importedRoutine.parameters = New TCompilerIrParameter[genericMethod.parameters.length]
					For Local parameterIndex:Int = 0 Until genericMethod.parameters.length
						Local sourceParameter:TGenericTemplateValueParameter = genericMethod.parameters[parameterIndex]
						Local parameter:TCompilerIrParameter = New TCompilerIrParameter
						parameter.symbolId = importedRoutine.routineId + "_parameter_" + parameterIndex
						parameter.name = sourceParameter.name
						parameter.passingMode = sourceParameter.passingMode
						ConfigureGenericIrParameter(parameter, sourceParameter.semanticType)
						importedRoutine.parameters[parameterIndex] = parameter
					Next
					importedStruct.routines :+ [importedRoutine]
				Next
				Local hasZeroArgumentStructConstructor:Int
				If unit.ir.constructors.length Then
					For Local genericConstructor:TCompilerGenericMethodIr = EachIn unit.ir.constructors
						Local importedConstructor:TCompilerIrImportedStructRoutine = New TCompilerIrImportedStructRoutine
						importedConstructor.routineId = importedStruct.importedStructId + "_new_" + TCompilerStableDigest.Sha256(genericConstructor.signatureKey)[..16]
						importedConstructor.name = "New"
						importedConstructor.objectNewAbiName = genericConstructor.abiName
						importedConstructor.returnType = importedStruct.semanticType
						importedConstructor.isConstructor = True
						importedConstructor.source = GenericIrSource(genericConstructor.source)
						importedConstructor.parameters = New TCompilerIrParameter[genericConstructor.parameters.length]
						For Local parameterIndex:Int = 0 Until genericConstructor.parameters.length
							Local sourceParameter:TGenericTemplateValueParameter = genericConstructor.parameters[parameterIndex]
							Local parameter:TCompilerIrParameter = New TCompilerIrParameter
							parameter.symbolId = importedConstructor.routineId + "_parameter_" + parameterIndex
							parameter.name = sourceParameter.name
							parameter.passingMode = sourceParameter.passingMode
							ConfigureGenericIrParameter(parameter, sourceParameter.semanticType)
							parameter.isOptional = sourceParameter.optional
							importedConstructor.parameters[parameterIndex] = parameter
						Next
						importedStruct.routines :+ [importedConstructor]
						If Not genericConstructor.parameters.length Then hasZeroArgumentStructConstructor = True
					Next
				End If
				If Not hasZeroArgumentStructConstructor Then
					Local defaultConstructor:TCompilerIrImportedStructRoutine = New TCompilerIrImportedStructRoutine
					defaultConstructor.routineId = importedStruct.importedStructId + "_default_new"
					defaultConstructor.name = "New"
					defaultConstructor.objectNewAbiName = unit.specialization.readableAbiName + "_New_ObjectNew"
					defaultConstructor.returnType = importedStruct.semanticType
					defaultConstructor.isConstructor = True
					importedStruct.routines :+ [defaultConstructor]
				End If
				IndexGenericTypeName(genericStructsByTypeName, importedStruct.semanticType, importedStruct)
				importedStructsByAbiName.Insert(importedStruct.abiName.ToLower(), importedStruct)
				result.importedStructs :+ [importedStruct]
				result.genericInstances :+ [unit.specialization.identityDigest]
				Continue
			End If
			Local importedClass:TCompilerIrImportedClass = TCompilerIrImportedClass(importedBySpecialization.ValueForKey(unit.specialization))
			If Not importedClass Then Continue
			BuildGenericStaticGlobals(unit, importedClass.semanticType)
			For Local irField:TCompilerGenericFieldIr = EachIn unit.ir.fields
				If irField.semanticType And (irField.semanticType.kind = TEMPLATE_TYPE_NAMED Or irField.semanticType.CanonicalName() = "string" Or irField.semanticType.CanonicalName() = "object") Then importedClass.hasManagedFields = True
				Local importedField:TCompilerIrImportedField = New TCompilerIrImportedField
				importedField.fieldId = importedClass.importedClassId + "_field_" + importedClass.fields.length
				importedField.declaringImportedClassId = importedClass.importedClassId
				importedField.name = irField.name
				importedField.abiName = irField.abiName
				ConfigureGenericIrField(importedField, irField.semanticType)
				importedField.source = GenericIrSource(irField.source)
				importedClass.fields :+ [importedField]
			Next
			For Local irMethod:TCompilerGenericMethodIr = EachIn unit.ir.methods
				Local importedMethod:TCompilerIrImportedMethod = New TCompilerIrImportedMethod
				importedMethod.methodId = importedClass.importedClassId + "_method_" + importedClass.methods.length
				importedMethod.declaringImportedClassId = importedClass.importedClassId
				importedMethod.name = irMethod.name
				importedMethod.abiName = irMethod.abiName
				importedMethod.slotName = irMethod.slotName
				importedMethod.isDestructor = irMethod.isDestructor
				importedMethod.isTypeFunction = irMethod.isTypeFunction
				Local returnShape:TCompilerIrParameter = New TCompilerIrParameter
				returnShape.symbolId = importedMethod.methodId + "_return"
				ConfigureGenericIrParameter(returnShape, irMethod.returnType)
				importedMethod.returnType = returnShape.semanticType
				importedMethod.callableReturnType = returnShape.callableReturnType
				importedMethod.callableReturnParameters = returnShape.callableParameters
				importedMethod.source = GenericIrSource(irMethod.source)
				importedMethod.parameters = New TCompilerIrParameter[irMethod.parameters.length]
				For Local parameterIndex:Int = 0 Until irMethod.parameters.length
					Local sourceParameter:TGenericTemplateValueParameter = irMethod.parameters[parameterIndex]
					Local parameter:TCompilerIrParameter = New TCompilerIrParameter
					parameter.symbolId = importedMethod.methodId + "_parameter_" + parameterIndex
					parameter.name = sourceParameter.name
					parameter.passingMode = sourceParameter.passingMode
					ConfigureGenericIrParameter(parameter, sourceParameter.semanticType)
					importedMethod.parameters[parameterIndex] = parameter
				Next
				importedClass.methods :+ [importedMethod]
				If irMethod.isDestructor Then Continue
				Local functionSlot:TCompilerIrClassFunctionSlot = New TCompilerIrClassFunctionSlot
				functionSlot.slotId = irMethod.slotName
				functionSlot.dispatchKey = irMethod.slotName
				functionSlot.declaringImportedClassId = importedClass.importedClassId
				functionSlot.receiverImportedClassId = importedClass.importedClassId
				functionSlot.functionId = importedMethod.methodId
				functionSlot.name = importedMethod.name
				functionSlot.abiName = importedMethod.abiName
				functionSlot.slotName = importedMethod.slotName
				functionSlot.returnType = importedMethod.returnType
				functionSlot.callableReturnType = importedMethod.callableReturnType
				functionSlot.callableReturnParameters = importedMethod.callableReturnParameters
				functionSlot.parameters = importedMethod.parameters
				functionSlot.isMethod = Not irMethod.isTypeFunction
				functionSlot.source = importedMethod.source
				importedClass.functionSlots :+ [functionSlot]
			Next
			Local hasZeroArgumentConstructor:Int
			If unit.ir.constructors.length Then
				For Local genericConstructor:TCompilerGenericMethodIr = EachIn unit.ir.constructors
					Local constructor:TCompilerIrImportedConstructor = New TCompilerIrImportedConstructor
					constructor.constructorId = importedClass.importedClassId + "_new_" + TCompilerStableDigest.Sha256(genericConstructor.signatureKey)[..16]
					constructor.declaringImportedClassId = importedClass.importedClassId
					constructor.abiName = unit.specialization.readableAbiName + "_ctor"
					constructor.implementationAbiName = genericConstructor.abiName + "_init"
					constructor.objectNewAbiName = genericConstructor.abiName
					constructor.initializesLayout = genericConstructor.ordinaryConstructorAbiName.length <> 0
					constructor.parameters = New TCompilerIrParameter[genericConstructor.parameters.length]
					For Local parameterIndex:Int = 0 Until genericConstructor.parameters.length
						Local sourceParameter:TGenericTemplateValueParameter = genericConstructor.parameters[parameterIndex]
						Local parameter:TCompilerIrParameter = New TCompilerIrParameter
						parameter.name = sourceParameter.name
						parameter.passingMode = sourceParameter.passingMode
						ConfigureGenericIrParameter(parameter, sourceParameter.semanticType)
						parameter.isOptional = sourceParameter.optional
						constructor.parameters[parameterIndex] = parameter
					Next
					importedClass.constructors :+ [constructor]
					If Not genericConstructor.parameters.length Then hasZeroArgumentConstructor = True
				Next
			End If
			If Not hasZeroArgumentConstructor Then
				Local constructor:TCompilerIrImportedConstructor = New TCompilerIrImportedConstructor
				constructor.constructorId = importedClass.importedClassId + "_default_new"
				constructor.declaringImportedClassId = importedClass.importedClassId
				constructor.abiName = unit.specialization.readableAbiName + "_ctor"
				constructor.objectNewAbiName = unit.specialization.readableAbiName + "_New"
				importedClass.constructors :+ [constructor]
			End If
			result.genericInstances :+ [unit.specialization.identityDigest]
		Next
		For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
			If Not unit Or Not unit.specialization Or Not unit.ir Then Continue
			If unit.ir.isInterface Then
				Local genericInterface:TCompilerIrInterface = TCompilerIrInterface(importedBySpecialization.ValueForKey(unit.specialization))
				If Not genericInterface Then Continue
				For Local inheritedInterfaceNode:TGenericSpecializationNode = EachIn unit.ir.inheritedInterfaces
					Local inheritedInterface:TCompilerIrInterface = TCompilerIrInterface(importedBySpecialization.ValueForKey(inheritedInterfaceNode))
					If inheritedInterface Then genericInterface.baseInterfaceIds :+ [inheritedInterface.interfaceId]
				Next
				Continue
			End If
			If unit.ir.isStruct Then
				Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedBySpecialization.ValueForKey(unit.specialization))
				If Not importedStruct Then Continue
				For Local fieldIndex:Int = 0 Until unit.ir.fields.length
					Local genericField:TCompilerGenericFieldIr = unit.ir.fields[fieldIndex]
					Local fieldType:TTemplateTypeReference = genericField.semanticType
					If fieldType And fieldType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then fieldType = fieldType.elementType
					Local target:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(fieldType, unit.ir)
					If Not target Or target.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT Then Continue
					Local nestedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedBySpecialization.ValueForKey(target))
					If nestedStruct Then
						If genericField.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
							importedStruct.fields[fieldIndex].staticArrayImportedStructId = nestedStruct.importedStructId
						Else
							importedStruct.fields[fieldIndex].importedStructId = nestedStruct.importedStructId
						End If
					End If
				Next
				Continue
			End If
			Local importedClass:TCompilerIrImportedClass = TCompilerIrImportedClass(importedBySpecialization.ValueForKey(unit.specialization))
			If Not importedClass Then Continue
			If unit.ir.baseSpecialization Then
				Local importedBase:TCompilerIrImportedClass = TCompilerIrImportedClass(importedBySpecialization.ValueForKey(unit.ir.baseSpecialization))
				If importedBase Then importedClass.baseImportedClassId = importedBase.importedClassId
			End If
			For Local implementedInterfaceNode:TGenericSpecializationNode = EachIn unit.ir.implementedInterfaces
				Local implementedInterface:TCompilerIrInterface = TCompilerIrInterface(importedBySpecialization.ValueForKey(implementedInterfaceNode))
				If implementedInterface Then importedClass.implementedInterfaceIds :+ [implementedInterface.interfaceId]
			Next
			For Local fieldIndex:Int = 0 Until unit.ir.fields.length
				Local declaringNode:TGenericSpecializationNode = unit.ir.fields[fieldIndex].declaringSpecialization
				If Not declaringNode Then Continue
				Local owner:TCompilerIrImportedClass = TCompilerIrImportedClass(importedBySpecialization.ValueForKey(declaringNode))
				If owner Then importedClass.fields[fieldIndex].declaringImportedClassId = owner.importedClassId
			Next
			Local functionSlotIndex:Int
			For Local methodIndex:Int = 0 Until unit.ir.methods.length
				Local genericMethod:TCompilerGenericMethodIr = unit.ir.methods[methodIndex]
				Local owner:TCompilerIrImportedClass
				If genericMethod.declaringSpecialization Then owner = TCompilerIrImportedClass(importedBySpecialization.ValueForKey(genericMethod.declaringSpecialization))
				If owner Then
					importedClass.methods[methodIndex].declaringImportedClassId = owner.importedClassId
					If Not genericMethod.isDestructor Then
						importedClass.functionSlots[functionSlotIndex].declaringImportedClassId = owner.importedClassId
						importedClass.functionSlots[functionSlotIndex].receiverImportedClassId = owner.importedClassId
					End If
				End If
				If Not genericMethod.isDestructor Then functionSlotIndex :+ 1
			Next
		Next
		Local managedChanged:Int = True
		While managedChanged
			managedChanged = False
			For Local importedStruct:TCompilerIrImportedStruct = EachIn result.importedStructs
				If importedStruct.containsManagedReferences Then Continue
				For Local importedField:TCompilerIrImportedField = EachIn importedStruct.fields
					Local nestedImportedStructId:String = importedField.importedStructId
					If importedField.staticArrayImportedStructId.length Then nestedImportedStructId = importedField.staticArrayImportedStructId
					If Not nestedImportedStructId.length Then Continue
					Local nestedStruct:TCompilerIrImportedStruct = ImportedStructByIrId(nestedImportedStructId)
					If nestedStruct And nestedStruct.containsManagedReferences Then
						importedStruct.containsManagedReferences = True
						managedChanged = True
						Exit
					End If
				Next
			Next
		Wend
	End Method

	Method BuildGenericStaticGlobals(unit:TCompilerGenericUnit, semanticType:String)
		If Not unit Or Not unit.ir Or Not unit.specialization Then Return
		For Local staticField:TCompilerGenericFieldIr = EachIn unit.ir.staticFields
			Local externalGlobal:TCompilerIrExternalGlobal = New TCompilerIrExternalGlobal
			externalGlobal.symbolId = "extg" + nextExternalGlobalId
			nextExternalGlobalId :+ 1
			externalGlobal.sourceName = staticField.name
			externalGlobal.abiName = staticField.abiName
			externalGlobal.originModule = unit.specialization.artifact.identity.moduleName
			externalGlobal.source = GenericIrSource(staticField.source)
			externalGlobal.isPublished = True
			Local shape:TCompilerIrParameter = New TCompilerIrParameter
			ConfigureGenericIrParameter(shape, staticField.semanticType)
			externalGlobal.semanticType = shape.semanticType
			externalGlobal.callableReturnType = shape.callableReturnType
			externalGlobal.callableParameters = shape.callableParameters
			externalGlobal.isThreadedGlobal = staticField.isThreadedGlobal
			genericStaticGlobalsByKey.Insert(GenericStaticGlobalKey(semanticType, staticField.name), externalGlobal)
			result.externalGlobals :+ [externalGlobal]
		Next
	End Method

	Function GenericStaticGlobalKey:String(semanticType:String, memberName:String)
		Return semanticType.ToLower() + "::" + memberName.ToLower()
	End Function

	Method ResolveGenericStructRuntimeLayouts()
		' Application-local Struct arguments cross into separately compiled generic
		' specialization units. Expose their stable layout and Array support ABI in
		' the owning source header just as for a public field layout.
		If genericPlan Then
			For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
				If Not unit Or Not unit.specialization Then Continue
				For Local argument:TTemplateTypeReference = EachIn unit.specialization.key.typeArguments
					ExposeGenericRuntimeStructArgument(argument)
				Next
				For Local argument:TTemplateTypeReference = EachIn unit.specialization.key.containingTypeArguments
					ExposeGenericRuntimeStructArgument(argument)
				Next
			Next
		End If
		For Local importedStruct:TCompilerIrImportedStruct = EachIn result.importedStructs
			If Not importedStruct.isGenericSpecialization Then Continue
			For Local importedField:TCompilerIrImportedField = EachIn importedStruct.fields
				Local runtimeTypeName:String = importedField.semanticType
				Local isStaticArray:Int = importedField.isStaticArray
				If isStaticArray Then runtimeTypeName = importedField.staticArrayElementType
				If Not runtimeTypeName.ToLower().StartsWith("@runtime-struct:") Then Continue
				Local runtimeAbiName:String = runtimeTypeName[16..]
				For Local sourceStruct:TCompilerIrStruct = EachIn result.structs
					If sourceStruct.abiName.ToLower() <> runtimeAbiName.ToLower() Then Continue
					If isStaticArray Then
						importedField.staticArrayStructId = sourceStruct.structId
					Else
						importedField.structId = sourceStruct.structId
					End If
					If sourceStruct.containsManagedReferences Then importedStruct.containsManagedReferences = True
					Exit
				Next
			Next
		Next
		Local managedChanged:Int = True
		While managedChanged
			managedChanged = False
			For Local importedStruct:TCompilerIrImportedStruct = EachIn result.importedStructs
				If Not importedStruct.isGenericSpecialization Or importedStruct.containsManagedReferences Then Continue
				For Local importedField:TCompilerIrImportedField = EachIn importedStruct.fields
					Local sourceStructId:String = importedField.structId
					If importedField.staticArrayStructId.length Then sourceStructId = importedField.staticArrayStructId
					If sourceStructId.length Then
						Local sourceStruct:TCompilerIrStruct
						For Local candidate:TCompilerIrStruct = EachIn result.structs
							If candidate.structId = sourceStructId Then sourceStruct = candidate; Exit
						Next
						If sourceStruct And sourceStruct.containsManagedReferences Then
							importedStruct.containsManagedReferences = True
							managedChanged = True
							Exit
						End If
					End If
					Local nestedImportedId:String = importedField.importedStructId
					If importedField.staticArrayImportedStructId.length Then nestedImportedId = importedField.staticArrayImportedStructId
					If nestedImportedId.length Then
						Local nestedImported:TCompilerIrImportedStruct = ImportedStructByIrId(nestedImportedId)
						If nestedImported And nestedImported.containsManagedReferences Then
							importedStruct.containsManagedReferences = True
							managedChanged = True
							Exit
						End If
					End If
				Next
			Next
		Wend
	End Method

	Method ExposeGenericRuntimeStructArgument(value:TTemplateTypeReference)
		If Not value Then Return
		If value.elementType Then ExposeGenericRuntimeStructArgument(value.elementType)
		For Local argument:TTemplateTypeReference = EachIn value.arguments
			ExposeGenericRuntimeStructArgument(argument)
		Next
		If value.runtimeKind <> TEMPLATE_RUNTIME_STRUCT Or Not value.runtimeAbiName.length Then Return
		For Local sourceStruct:TCompilerIrStruct = EachIn result.structs
			If sourceStruct.abiName.ToLower() <> value.runtimeAbiName.ToLower() Then Continue
			ExposeStructLayout(sourceStruct)
			Return
		Next
	End Method

	Function GenericSemanticTypeName:String(node:TGenericSpecializationNode)
		Local result:String = node.artifact.identity.qualifiedName + "<"
		For Local index:Int = 0 Until node.key.typeArguments.length
			If index Then result :+ ", "
			Local argument:TTemplateTypeReference = node.key.typeArguments[index]
			result :+ GenericArgumentDisplayName(argument)
		Next
		Return result + ">"
	End Function

	Function IndexGenericTypeName(index:TMap, semanticType:String, value:Object)
		If Not index Or Not semanticType.length Or Not value Then Return
		index.Insert(semanticType.ToLower(), value)
		Local argumentStart:Int = semanticType.Find("<")
		If argumentStart < 0 Then Return
		Local ownerName:String = semanticType[..argumentStart]
		Local separator:Int = ownerName.FindLast(".")
		If separator >= 0 Then index.Insert((ownerName[separator + 1..] + semanticType[argumentStart..]).ToLower(), value)
	End Function

	Function GenericArgumentDisplayName:String(value:TTemplateTypeReference)
		If Not value Then Return "?"
		If value.kind = TEMPLATE_TYPE_BUILTIN Then Return CanonicalBuiltinDisplayName(value.symbolName)
		If value.kind = TEMPLATE_TYPE_POINTER Then Return GenericArgumentDisplayName(value.elementType) + " Ptr"
		If value.kind = TEMPLATE_TYPE_ARRAY Then
			Local suffix:String = "["
			For Local rankIndex:Int = 1 Until value.rank
				suffix :+ ","
			Next
			Return GenericArgumentDisplayName(value.elementType) + suffix + "]"
		End If
		If value.kind = TEMPLATE_TYPE_CLOSURE Then
			Local result:String = "Closure<"
			If value.elementType And value.elementType.CanonicalName() <> "void" Then result :+ GenericArgumentDisplayName(value.elementType)
			result :+ "("
			For Local index:Int = 0 Until value.arguments.length
				If index Then result :+ ", "
				Local parameterName:String = "arg" + index
				If index < value.callableParameterNames.length And value.callableParameterNames[index].length Then parameterName = value.callableParameterNames[index]
				result :+ parameterName + ":" + GenericArgumentDisplayName(value.arguments[index])
				If index < value.callableParameterModes.length And value.callableParameterModes[index] = PARAMETER_PASS_VAR Then result :+ " Var"
			Next
			Return result + ")>"
		End If
		If value.kind <> TEMPLATE_TYPE_NAMED Then Return value.CanonicalName()
		Local result:String = value.symbolName
		If value.arguments.length Then
			result :+ "<"
			For Local index:Int = 0 Until value.arguments.length
				If index Then result :+ ", "
				result :+ GenericArgumentDisplayName(value.arguments[index])
			Next
			result :+ ">"
		End If
		Return result
	End Function

	Method GenericIrTypeName:String(value:TTemplateTypeReference)
		If Not value Then Return ""
		If value.kind = TEMPLATE_TYPE_BUILTIN Then Return CanonicalBuiltinDisplayName(value.symbolName)
		If value.kind = TEMPLATE_TYPE_POINTER And value.elementType Then
			' An Enum pointer has the same element layout as its integral value
			' type. The generic unit retains the Enum identity separately.
			If value.elementType.kind = TEMPLATE_TYPE_NAMED And value.elementType.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return CanonicalBuiltinDisplayName(value.elementType.runtimeValueType) + " Ptr"
			Return GenericIrTypeName(value.elementType) + " Ptr"
		End If
		If value.kind = TEMPLATE_TYPE_ARRAY And value.elementType Then
			Local suffix:String = "["
			For Local rankIndex:Int = 1 Until value.rank
				suffix :+ ","
			Next
			Return GenericIrTypeName(value.elementType) + suffix + "]"
		End If
		If value.kind = TEMPLATE_TYPE_CLOSURE Then
			Local result:String = "Closure<"
			If value.elementType And value.elementType.CanonicalName() <> "void" Then result :+ GenericIrTypeName(value.elementType)
			result :+ "("
			For Local index:Int = 0 Until value.arguments.length
				If index Then result :+ ","
				Local parameterName:String = "arg" + index
				If index < value.callableParameterNames.length And value.callableParameterNames[index].length Then parameterName = value.callableParameterNames[index]
				result :+ parameterName + ":" + GenericIrTypeName(value.arguments[index])
				If index < value.callableParameterModes.length And value.callableParameterModes[index] = PARAMETER_PASS_VAR Then result :+ " Var"
			Next
			Return result + ")>"
		End If
		If value.kind = TEMPLATE_TYPE_NAMED Then
			Local specialization:TGenericSpecializationNode = NamedGenericSpecialization(value)
			If specialization Then Return GenericSemanticTypeName(specialization)
			If value.runtimeKind = TEMPLATE_RUNTIME_CLASS And value.runtimeAbiName.length Then
				EnsureImportedRuntimeClass(value.runtimeAbiName)
				Return "@runtime-class:" + value.runtimeAbiName
			End If
			If value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE And value.runtimeAbiName.length Then
				Local runtimeType:String = "@runtime-interface:" + value.runtimeAbiName
				' A generic specialization can carry an interface supplied by an
				' imported module without otherwise referring to that interface in
				' this source unit. Make its managed ABI visible to the C backend.
				If Not EnsureImportedRuntimeInterface(value.runtimeAbiName) Then RegisterOpaqueInterfaceType(runtimeType)
				Return runtimeType
			End If
			If value.runtimeKind = TEMPLATE_RUNTIME_STRUCT And value.runtimeAbiName.length Then
				EnsureImportedRuntimeStruct(value.runtimeAbiName)
				Return "@runtime-struct:" + value.runtimeAbiName
			End If
			If value.runtimeKind = TEMPLATE_RUNTIME_ENUM And value.runtimeAbiName.length Then Return "@runtime-enum:" + value.runtimeAbiName
		End If
		Return value.CanonicalName()
	End Method

	Method ConfigureGenericIrParameter(parameter:TCompilerIrParameter, value:TTemplateTypeReference)
		If Not parameter Or Not value Then Return
		parameter.semanticType = GenericIrTypeName(value)
		If value.kind = TEMPLATE_TYPE_STATIC_ARRAY And value.elementType Then
			parameter.isStaticArray = True
			parameter.staticArrayElementType = GenericIrTypeName(value.elementType)
			parameter.staticArrayLength = Int(value.staticArrayLength)
			If value.elementType.kind = TEMPLATE_TYPE_NAMED And value.elementType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
				Local staticStruct:TCompilerIrImportedStruct = EnsureImportedRuntimeStruct(value.elementType.runtimeAbiName)
				If staticStruct Then parameter.staticArrayImportedStructId = staticStruct.importedStructId
			End If
			Return
		End If
		If value.kind <> TEMPLATE_TYPE_CALLABLE Or Not value.elementType Then Return
		parameter.callableReturnType = GenericIrTypeName(value.elementType)
		parameter.callableParameters = New TCompilerIrParameter[value.arguments.length]
		For Local index:Int = 0 Until value.arguments.length
			Local callableParameter:TCompilerIrParameter = New TCompilerIrParameter
			callableParameter.symbolId = parameter.symbolId + "_callable_" + index
			callableParameter.name = "p" + index
			callableParameter.passingMode = PARAMETER_PASS_VALUE
			If index < value.callableParameterModes.length Then callableParameter.passingMode = value.callableParameterModes[index]
			ConfigureGenericIrParameter(callableParameter, value.arguments[index])
			parameter.callableParameters[index] = callableParameter
		Next
	End Method

	Method ConfigureGenericIrField(fieldRecord:TCompilerIrImportedField, value:TTemplateTypeReference)
		If Not fieldRecord Or Not value Then Return
		fieldRecord.semanticType = GenericIrTypeName(value)
		If value.kind = TEMPLATE_TYPE_STATIC_ARRAY And value.elementType Then
			fieldRecord.isStaticArray = True
			fieldRecord.staticArrayElementType = GenericIrTypeName(value.elementType)
			fieldRecord.staticArrayLength = value.staticArrayLength
			If value.elementType.kind = TEMPLATE_TYPE_NAMED And value.elementType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
				Local staticStruct:TCompilerIrImportedStruct = EnsureImportedRuntimeStruct(value.elementType.runtimeAbiName)
				If staticStruct Then fieldRecord.staticArrayImportedStructId = staticStruct.importedStructId
			End If
			Return
		End If
		If value.kind = TEMPLATE_TYPE_CALLABLE Then
			Local callableShape:TCompilerIrParameter = New TCompilerIrParameter
			callableShape.symbolId = fieldRecord.fieldId + "_callable"
			ConfigureGenericIrParameter(callableShape, value)
			fieldRecord.callableReturnType = callableShape.callableReturnType
			fieldRecord.callableParameters = callableShape.callableParameters
			Return
		End If
		If value.kind = TEMPLATE_TYPE_NAMED And value.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
			Local nestedStruct:TCompilerIrImportedStruct = EnsureImportedRuntimeStruct(value.runtimeAbiName)
			If nestedStruct Then fieldRecord.importedStructId = nestedStruct.importedStructId
		End If
	End Method

	Method GenericTypeContainsDirectManagedReference:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not value Then Return False
		If value.kind = TEMPLATE_TYPE_ARRAY Then Return True
		If value.kind = TEMPLATE_TYPE_CLOSURE Then Return True
		If value.kind = TEMPLATE_TYPE_STATIC_ARRAY Then Return GenericTypeContainsDirectManagedReference(value.elementType, ir)
		If value.kind = TEMPLATE_TYPE_BUILTIN Then
			Local builtinName:String = value.symbolName.ToLower()
			Return builtinName = "string" Or builtinName = "object"
		End If
		If value.kind <> TEMPLATE_TYPE_NAMED Then Return False
		If value.runtimeKind = TEMPLATE_RUNTIME_CLASS Or value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Then Return True
		Local referenced:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
		Return referenced And referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT
	End Method

	Method EnsureImportedRuntimeClass:TCompilerIrImportedClass(abiName:String)
		If Not abiName.length Then Return Null
		Local existing:TCompilerIrImportedClass = TCompilerIrImportedClass(importedClassesByAbiName.ValueForKey(abiName.ToLower()))
		If existing Then Return existing
		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return Null
		Return EnsureImportedRuntimeClassInScope(analysis.model.globalScope, abiName)
	End Method

	Method EnsureImportedRuntimeInterface:TCompilerIrInterface(abiName:String)
		If Not abiName.length Then Return Null
		Local existing:TCompilerIrInterface = TCompilerIrInterface(interfacesByAbiName.ValueForKey(abiName.ToLower()))
		If existing Then Return existing
		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return Null
		Return EnsureImportedRuntimeInterfaceInScope(analysis.model.globalScope, abiName)
	End Method

	Method EnsureImportedRuntimeInterfaceInScope:TCompilerIrInterface(scope:TScope, abiName:String)
		If Not scope Then Return Null
		For Local symbol:TSymbol = EachIn scope.declaredSymbols
			If Not symbol Or symbol.kind <> SYMBOL_INTERFACE Or Not symbol.isImported Then Continue
			If symbol.externalName.ToLower() = abiName.ToLower() Then Return EnsureInterfaceShell(symbol)
		Next
		For Local child:TScope = EachIn scope.children
			Local found:TCompilerIrInterface = EnsureImportedRuntimeInterfaceInScope(child, abiName)
			If found Then Return found
		Next
		Return Null
	End Method

	Method EnsureImportedRuntimeClassInScope:TCompilerIrImportedClass(scope:TScope, abiName:String)
		If Not scope Then Return Null
		For Local symbol:TSymbol = EachIn scope.declaredSymbols
			If Not symbol Or symbol.kind <> SYMBOL_TYPE Or Not symbol.isImported Then Continue
			If symbol.externalName.ToLower() = abiName.ToLower() Then Return EnsureImportedClass(symbol)
		Next
		For Local child:TScope = EachIn scope.children
			Local found:TCompilerIrImportedClass = EnsureImportedRuntimeClassInScope(child, abiName)
			If found Then Return found
		Next
		Return Null
	End Method

	Method EnsureImportedRuntimeStruct:TCompilerIrImportedStruct(abiName:String)
		If Not abiName.length Then Return Null
		Local existing:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsByAbiName.ValueForKey(abiName.ToLower()))
		If existing Then Return existing
		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return Null
		Return EnsureImportedRuntimeStructInScope(analysis.model.globalScope, abiName)
	End Method

	Method EnsureImportedRuntimeStructInScope:TCompilerIrImportedStruct(scope:TScope, abiName:String)
		If Not scope Then Return Null
		For Local symbol:TSymbol = EachIn scope.declaredSymbols
			If Not symbol Or symbol.kind <> SYMBOL_STRUCT Or Not symbol.isImported Then Continue
			If symbol.externalName.ToLower() = abiName.ToLower() Then Return EnsureImportedStruct(symbol)
		Next
		For Local child:TScope = EachIn scope.children
			Local found:TCompilerIrImportedStruct = EnsureImportedRuntimeStructInScope(child, abiName)
			If found Then Return found
		Next
		Return Null
	End Method

	Method NamedGenericSpecialization:TGenericSpecializationNode(value:TTemplateTypeReference)
		If Not value Or Not genericPlan Or value.kind <> TEMPLATE_TYPE_NAMED Then Return Null
		If Not genericPlan.registry Then Return Null
		For Local candidate:TGenericSpecializationNode = EachIn genericPlan.registry.nodes
			If Not candidate Then Continue
			If candidate.artifact.identity.qualifiedName.ToLower() <> value.symbolName.ToLower() Then Continue
			If candidate.key.typeArguments.length <> value.arguments.length Then Continue
			Local matches:Int = True
			For Local index:Int = 0 Until value.arguments.length
				If candidate.key.typeArguments[index].CanonicalName() <> value.arguments[index].CanonicalName() Then matches = False; Exit
			Next
			If matches Then Return candidate
		Next
		Return Null
	End Method

	' A specialization rejected by generic lowering or C-unit emission remains
	' in the registry but deliberately has no executable unit. Application IR
	' must not reinterpret a reference to that missing unit as an unsupported
	' ordinary expression and produce a secondary diagnostic.
	Method MissingExecutableGenericSpecialization:Int(value:TSemanticType)
		If Not value Or Not genericPlan Or Not genericPlan.registry Then Return False
		Local semanticName:String = TypeName(value).ToLower()
		For Local candidate:TGenericSpecializationNode = EachIn genericPlan.registry.nodes
			If Not candidate Or candidate.IsAbiReferenceOnly() Then Continue
			If GenericSemanticTypeName(candidate).ToLower() <> semanticName Then Continue
			For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
				If unit And unit.specialization = candidate Then Return False
			Next
			Return True
		Next
		Return False
	End Method

	Method GenericIrSource:TCompilerSourceLocation(value:TTemplateSourceLocation)
		If Not value Then Return Null
		Local result:TCompilerSourceLocation = New TCompilerSourceLocation
		result.path = value.path
		result.span = TSourceSpan.Create(value.start, value.length)
		result.line = value.line
		result.column = value.column
		result.debugSourceId = RegisterDebugSource(value.path)
		Return result
	End Method

	Function CanonicalBuiltinDisplayName:String(name:String)
		Select name.ToLower()
			Case "byte" Return "Byte"
			Case "short" Return "Short"
			Case "int" Return "Int"
			Case "uint" Return "UInt"
			Case "long" Return "Long"
			Case "ulong" Return "ULong"
			Case "longint" Return "LongInt"
			Case "ulongint" Return "ULongInt"
			Case "size_t" Return "Size_T"
			Case "float" Return "Float"
			Case "double" Return "Double"
			Case "string" Return "String"
			Case "object" Return "Object"
			Case "void" Return "Void"
		End Select
		Return name
	End Function

	Method BuildEnumShells()
		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return
		For Local symbol:TSymbol = EachIn analysis.model.globalScope.declaredSymbols
			If Not symbol Or symbol.kind <> SYMBOL_ENUM Or symbol.isImported Then Continue
			Local declaration:TEnumDeclarationSyntax = TEnumDeclarationSyntax(symbol.declaration)
			If Not declaration Then Continue
			Local underlyingType:TSemanticType = analysis.model.BuiltinType("Int")
			If declaration.underlyingType Then underlyingType = analysis.model.TypeOf(declaration.underlyingType)
			If Not IsSupportedEnumUnderlyingType(underlyingType) Then
				AddUnsupported("BMXC1101", TBccMessages.IrLoweringEnumUnderlyingTypeOutsideIntegralScalarSlice(TypeName(underlyingType)), declaration)
				Continue
			End If
			Local irEnum:TCompilerIrEnum = New TCompilerIrEnum
			irEnum.enumId = "en" + nextEnumId
			nextEnumId :+ 1
			irEnum.name = symbol.name
			irEnum.semanticType = TypeName(symbol.declaredType)
			irEnum.underlyingType = TypeName(underlyingType)
			irEnum.abiName = TCompilerDirectMethodAbi.OwnerAbiName(analysis.model, symbol)
			irEnum.visibility = symbol.visibility
			irEnum.isFlags = declaration.flagsToken <> Null
			irEnum.isPublished = analysis.model.moduleName.length And symbol.visibility = VISIBILITY_PUBLIC
			irEnum.source = SourceOf(declaration)
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If Not member Or member.kind <> SYMBOL_ENUM_MEMBER Then Continue
				Local constant:TConstantValue = analysis.model.SymbolConstantValue(member)
				If Not constant Or constant.kind <> CONSTANT_VALUE_INTEGER Then
					AddUnsupported("BMXC1101", TBccMessages.IrLoweringEnumMemberHasNoIntegralConstantValue(member.name), member.declaration)
					Continue
				End If
				Local value:TCompilerIrEnumValue = New TCompilerIrEnumValue
				value.name = member.name
				value.integerValue = constant.integerValue
				value.source = SourceOf(member.declaration)
				irEnum.values :+ [value]
			Next
			ConfigureEnumRuntime(irEnum, True)
			enumsBySymbol.Insert(symbol, irEnum)
			result.enums :+ [irEnum]
		Next
	End Method

	Method BuildFunctionLiteralShells(scope:TScope)
		If Not scope Then Return
		For Local child:TScope = EachIn scope.children
			If child And child.owner And TFunctionLiteralExpressionSyntax(child.owner.declaration) Then
				If Not HasOpenGenericOwner(child.parent) Then
					BuildRoutineShell(child.owner, Null)
				End If
			End If
			BuildFunctionLiteralShells(child)
		Next
	End Method

	Function HasOpenGenericOwner:Int(scope:TScope)
		While scope
			If scope.owner Then
				If scope.owner.genericArity > 0 Then Return True
				' Generic Type ownership is represented by the declaration header;
				' member routines themselves can have arity zero.
				Local typeDeclaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(scope.owner.declaration)
				If typeDeclaration And typeDeclaration.header And typeDeclaration.header.genericParameters.length Then Return True
			End If
			scope = scope.parent
		Wend
		Return False
	End Function

	Method BuildImportedEnumShells()
		If Not analysis Or Not analysis.model Then Return
		For Local scope:TScope = EachIn analysis.model.importedScopes
			If Not scope Then Continue
			For Local symbol:TSymbol = EachIn scope.declaredSymbols
				If symbol And symbol.kind = SYMBOL_ENUM And symbol.isImported Then EnsureImportedEnum(symbol)
			Next
		Next
	End Method

	Method BuildInterfaceShells()
		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return
		For Local symbol:TSymbol = EachIn analysis.model.globalScope.declaredSymbols
			If symbol And symbol.kind = SYMBOL_INTERFACE And Not symbol.isImported Then AddInterfaceShell(symbol)
		Next
		For Local symbol:TSymbol = EachIn interfaceSymbols
			CompleteInterfaceLayout(symbol)
		Next
	End Method

	Method PrepareDirectMethodLayoutAbis()
		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return
		Local visiting:TMap = New TMap
		IndexSourceRuntimeLayoutSymbols(analysis.model.globalScope)
		PrepareDirectMethodLayoutAbisInScope(analysis.model.globalScope, visiting)
		If genericPlan Then
			For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
				If Not unit Or Not unit.ir Then Continue
				For Local runtimeInterface:TTemplateTypeReference = EachIn unit.ir.implementedRuntimeInterfaces
					MarkTemplateRuntimeLayouts(runtimeInterface, visiting)
				Next
				For Local runtimeInterface:TTemplateTypeReference = EachIn unit.ir.inheritedRuntimeInterfaces
					MarkTemplateRuntimeLayouts(runtimeInterface, visiting)
				Next
				For Local fieldRecord:TCompilerGenericFieldIr = EachIn unit.ir.fields
					If fieldRecord Then
						MarkTemplateRuntimeLayouts(fieldRecord.semanticType, visiting)
						MarkTemplateNodeRuntimeLayouts(fieldRecord.initializer, visiting)
					End If
				Next
				For Local fieldRecord:TCompilerGenericFieldIr = EachIn unit.ir.staticFields
					If fieldRecord Then
						MarkTemplateRuntimeLayouts(fieldRecord.semanticType, visiting)
						MarkTemplateNodeRuntimeLayouts(fieldRecord.initializer, visiting)
					End If
				Next
				For Local methodRecord:TCompilerGenericMethodIr = EachIn unit.ir.methods
					MarkTemplateRoutineRuntimeLayouts(methodRecord, visiting)
				Next
				For Local constructorRecord:TCompilerGenericMethodIr = EachIn unit.ir.constructors
					MarkTemplateRoutineRuntimeLayouts(constructorRecord, visiting)
				Next
				MarkTemplateRoutineRuntimeLayouts(unit.ir.routine, visiting)
			Next
		End If
	End Method

	Method IndexSourceRuntimeLayoutSymbols(scope:TScope)
		If Not scope Then Return
		For Local symbol:TSymbol = EachIn scope.declaredSymbols
			If Not symbol Or symbol.isImported Or symbol.genericArity Then Continue
			If symbol.kind <> SYMBOL_TYPE And symbol.kind <> SYMBOL_STRUCT And symbol.kind <> SYMBOL_INTERFACE Then Continue
			Local abiName:String = TCompilerDirectMethodAbi.OwnerAbiName(analysis.model, symbol).ToLower()
			If abiName.length And Not sourceRuntimeLayoutSymbolsByAbi.Contains(abiName) Then sourceRuntimeLayoutSymbolsByAbi.Insert(abiName, symbol)
		Next
		For Local child:TScope = EachIn scope.children
			IndexSourceRuntimeLayoutSymbols(child)
		Next
	End Method

	Method PrepareDirectMethodLayoutAbisInScope(scope:TScope, visiting:TMap)
		If Not scope Then Return
		For Local symbol:TSymbol = EachIn scope.declaredSymbols
			If Not symbol Or symbol.isImported Then Continue
			If TCompilerDirectMethodAbi.HasGenericMethod(symbol) Then MarkDirectMethodLayout(symbol, visiting)
			If (symbol.kind = SYMBOL_TYPE Or symbol.kind = SYMBOL_STRUCT) And symbol.memberScope Then
				PrepareDirectMethodLayoutAbisInScope(symbol.memberScope, visiting)
			End If
		Next
	End Method

	Method MarkDirectMethodLayout(symbol:TSymbol, visiting:TMap)
		If Not symbol Or symbol.isImported Or symbol.genericArity Or directMethodLayoutSymbols.Contains(symbol) Or visiting.Contains(symbol) Then Return
		If symbol.kind <> SYMBOL_TYPE And symbol.kind <> SYMBOL_STRUCT And symbol.kind <> SYMBOL_INTERFACE Then Return
		visiting.Insert(symbol, symbol)
		directMethodLayoutSymbols.Insert(symbol, symbol)
		If symbol.kind = SYMBOL_TYPE Then
			Local baseType:TNamedSemanticType = TNamedSemanticType(ExplicitBaseType(symbol))
			If baseType And baseType.symbol Then MarkDirectMethodLayout(baseType.symbol, visiting)
		End If
		visiting.Remove(symbol)
	End Method

	Method MarkTemplateRoutineRuntimeLayouts(routine:TCompilerGenericMethodIr, visiting:TMap)
		If Not routine Then Return
		MarkTemplateRuntimeLayouts(routine.returnType, visiting)
		MarkTemplateRuntimeLayouts(routine.receiverType, visiting)
		For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
			If parameter Then
				MarkTemplateRuntimeLayouts(parameter.semanticType, visiting)
				MarkTemplateNodeRuntimeLayouts(parameter.defaultValue, visiting)
			End If
		Next
		MarkTemplateNodeRuntimeLayouts(routine.body, visiting)
		For Local argument:TGenericTemplateNode = EachIn routine.delegationArguments
			MarkTemplateNodeRuntimeLayouts(argument, visiting)
		Next
	End Method

	Method MarkTemplateNodeRuntimeLayouts(node:TGenericTemplateNode, visiting:TMap)
		If Not node Then Return
		MarkTemplateRuntimeLayouts(node.semanticType, visiting)
		For Local child:TGenericTemplateNode = EachIn node.children
			MarkTemplateNodeRuntimeLayouts(child, visiting)
		Next
	End Method

	Method MarkTemplateRuntimeLayouts(value:TTemplateTypeReference, visiting:TMap)
		If Not value Then Return
		If value.runtimeAbiName.length And value.runtimeKind <> TEMPLATE_RUNTIME_NONE Then
			Local symbol:TSymbol = FindSourceRuntimeLayoutSymbol(value.runtimeAbiName)
			If symbol Then MarkDirectMethodLayout(symbol, visiting)
		End If
		MarkTemplateRuntimeLayouts(value.elementType, visiting)
		For Local argument:TTemplateTypeReference = EachIn value.arguments
			MarkTemplateRuntimeLayouts(argument, visiting)
		Next
	End Method

	Method FindSourceRuntimeLayoutSymbol:TSymbol(abiName:String)
		If Not abiName.length Then Return Null
		Return TSymbol(sourceRuntimeLayoutSymbolsByAbi.ValueForKey(abiName.ToLower()))
	End Method

	Method BuildStructShells()
		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return
		For Local symbol:TSymbol = EachIn analysis.model.globalScope.declaredSymbols
			If Not symbol Or symbol.kind <> SYMBOL_STRUCT Or symbol.isImported Then Continue
			Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(symbol.declaration)
			If Not declaration Then Continue
			If declaration.header And declaration.header.genericParameters.length Then
				If GenericStructTemplatePlanned(symbol) Then Continue
				AddUnsupported("BMXC1190", TBccMessages.IrLoweringGenericStructRequiresCanonicalSpecialization(), declaration)
				Continue
			End If
			Local irStruct:TCompilerIrStruct = New TCompilerIrStruct
			irStruct.structId = "st" + nextStructId
			nextStructId :+ 1
			irStruct.name = symbol.name
			Local isExternStruct:Int = IsExternStructDeclaration(declaration)
			irStruct.hasStableLocalAbi = isExternStruct Or (directMethodLayoutSymbols.Contains(symbol) And Not (analysis.model.moduleName.length And symbol.visibility = VISIBILITY_PUBLIC))
			If isExternStruct Then
				' A Struct declared inside Extern names a native C layout. Its
				' source name is the struct tag ABI; module qualification would
				' make the BlitzMax declaration incompatible with the native
				' routine that fills or consumes it.
				irStruct.abiName = symbol.name
			Else If irStruct.hasStableLocalAbi Then
				irStruct.abiName = TCompilerDirectMethodAbi.OwnerAbiName(analysis.model, symbol)
			Else
				irStruct.abiName = TCompilerAbiNamer.ClassName(analysis.model, symbol, irStruct.structId)
			End If
			irStruct.semanticType = TypeName(symbol.declaredType)
			irStruct.visibility = symbol.visibility
			irStruct.isPublished = analysis.model.moduleName.length And symbol.visibility = VISIBILITY_PUBLIC
			irStruct.source = SourceOf(declaration)
			irStruct.metadata = MetadataOf(symbol)
			structsBySymbol.Insert(symbol, irStruct)
			result.structs :+ [irStruct]
			structSymbols :+ [symbol]
		Next
		For Local symbol:TSymbol = EachIn structSymbols
			CompleteStructLayout(symbol)
		Next
		For Local symbol:TSymbol = EachIn structSymbols
			Local irStruct:TCompilerIrStruct = TCompilerIrStruct(structsBySymbol.ValueForKey(symbol))
			If irStruct And irStruct.isPublished Then ExposeStructLayout(irStruct)
		Next
	End Method

	Method IsExternStructDeclaration:Int(declaration:TTypeDeclarationSyntax)
		If Not declaration Then Return False
		For Local document:TSourceDocumentModel = EachIn documents
			If Not document Or Not document.tree Or Not document.tree.root Then Continue
			For Local node:TSyntaxNode = EachIn document.tree.root.members
				Local external:TExternBlockSyntax = TExternBlockSyntax(node)
				If external And external.body And ExternStatementsContain(external.body.statements, declaration) Then Return True
			Next
		Next
		Return False
	End Method

	Method ExternStatementsContain:Int(nodes:TSyntaxNode[], declaration:TTypeDeclarationSyntax)
		For Local node:TSyntaxNode = EachIn nodes
			If node = declaration Then Return True
		Next
		Return False
	End Method

	Method GenericStructTemplatePlanned:Int(symbol:TSymbol)
		If Not symbol Or Not genericPlan Then Return False
		If genericPlan.specializedSourceSymbols.Contains(symbol) Then Return True
		For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
			If Not unit Or Not unit.ir Or Not unit.ir.isStruct Then Continue
			If unit.specialization.artifact.identity.qualifiedName.ToLower() = symbol.QualifiedName().ToLower() Then Return True
			If unit.specialization.artifact.identity.qualifiedName.ToLower() = symbol.name.ToLower() Then Return True
		Next
		Return False
	End Method

	Method ExposeStructLayout(irStruct:TCompilerIrStruct)
		If Not irStruct Then Return
		If Not irStruct.isPublished And analysis And analysis.model And analysis.model.moduleName.length Then
			For Local symbol:TSymbol = EachIn structSymbols
				If TCompilerIrStruct(structsBySymbol.ValueForKey(symbol)) <> irStruct Then Continue
				' A non-public Struct embedded in a public value/object layout is a
				' compiler-visible ABI dependency. Give it a module-stable C identity
				' while retaining its source visibility in the compact interface.
				irStruct.abiName = TCompilerAbiNamer.PublishedLayoutTypeName(analysis.model, symbol)
				irStruct.hasStableLocalAbi = True
				For Local irField:TCompilerIrStructField = EachIn irStruct.fields
					irField.abiName = TCompilerAbiNamer.FieldName(irStruct.abiName, irField.name)
				Next
				Exit
			Next
		End If
		irStruct.isPublished = True
		For Local irField:TCompilerIrStructField = EachIn irStruct.fields
			Local nestedId:String = irField.structId
			If irField.staticArrayStructId.length Then nestedId = irField.staticArrayStructId
			If Not nestedId.length Then Continue
			Local nested:TCompilerIrStruct = StructById(nestedId)
			If nested And Not nested.isPublished Then ExposeStructLayout(nested)
		Next
	End Method

	Method CompleteStructLayout(symbol:TSymbol)
		If Not symbol Or completedStructLayouts.Contains(symbol) Then Return
		If visitingStructLayouts.Contains(symbol) Then
			AddUnsupported("BMXC1192", TBccMessages.IrLoweringStructValueLayoutCycle(symbol.name), symbol.declaration)
			Return
		End If
		Local irStruct:TCompilerIrStruct = TCompilerIrStruct(structsBySymbol.ValueForKey(symbol))
		If Not irStruct Then Return
		visitingStructLayouts.Insert(symbol, symbol)
		If symbol.memberScope Then
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If Not member Or member.kind <> SYMBOL_FIELD Then Continue
				Local staticArrayType:TStaticArraySemanticType = TStaticArraySemanticType(member.declaredType)
				Local fieldElementType:TSemanticType = member.declaredType
				If staticArrayType Then fieldElementType = staticArrayType.elementType
				Local nestedStruct:TCompilerIrStruct
				Local nestedImportedStruct:TCompilerIrImportedStruct
				Local named:TNamedSemanticType = TNamedSemanticType(fieldElementType)
				If named And named.symbol And named.symbol.kind = SYMBOL_STRUCT Then
					If named.symbol.isImported Then
						' Preserve the closed semantic type here. Passing only the imported
						' declaration symbol loses its type arguments and incorrectly asks
						' the ordinary imported-Struct path to lay out an open generic.
						nestedImportedStruct = ImportedStructForType(fieldElementType)
					Else
						CompleteStructLayout(named.symbol)
						nestedStruct = TCompilerIrStruct(structsBySymbol.ValueForKey(named.symbol))
					End If
				End If
				Local supportedField:Int
				If staticArrayType Then
					supportedField = IsSupportedStaticArrayType(staticArrayType)
				Else
					supportedField = nestedStruct <> Null Or nestedImportedStruct <> Null
					If Not supportedField Then supportedField = IsSupportedStructFieldType(member.declaredType)
				End If
				If Not supportedField Then
					AddUnsupported("BMXC1193", TBccMessages.IrLoweringStructFieldTypeOutsideLayoutSlice(TypeName(member.declaredType)), member.declaration)
					Continue
				End If
				If staticArrayType And nestedImportedStruct And Not ImportedStructHasDefaultHelper(nestedImportedStruct) Then
					AddUnsupported("BMXC1021", TBccMessages.IrLoweringImportedStructStaticArrayElementHelperMissing(TypeName(fieldElementType)), member.declaration)
					Continue
				End If
				Local irField:TCompilerIrStructField = New TCompilerIrStructField
				irField.fieldId = "sf" + irStruct.fields.length
				irField.name = member.name
				irField.abiName = TCompilerAbiNamer.FieldName(irStruct.abiName, member.name)
				irField.semanticType = TypeName(member.declaredType)
				Local callableType:TCallableSemanticType = TCallableSemanticType(member.declaredType)
				If callableType Then
					irField.callableReturnType = TypeName(callableType.returnType)
					irField.callableParameters = CallableParameters(callableType)
					irField.callableCallingConvention = callableType.callingConvention
				End If
				Local fieldArrayType:TArraySemanticType = TArraySemanticType(member.declaredType)
				Local fieldArrayCallable:TCallableSemanticType
				If fieldArrayType Then fieldArrayCallable = TCallableSemanticType(fieldArrayType.elementType)
				If fieldArrayCallable Then
					irField.arrayCallableReturnType = TypeName(fieldArrayCallable.returnType)
					irField.arrayCallableParameters = CallableParameters(fieldArrayCallable)
					irField.arrayCallableCallingConvention = fieldArrayCallable.callingConvention
					irField.arrayCallableRank = fieldArrayType.rank
				End If
				Local fieldDeclarator:TVariableDeclaratorSyntax = TVariableDeclaratorSyntax(member.declaration)
				If fieldDeclarator And fieldDeclarator.callableType Then
					If callableType Then ApplyCallableParameterNames(irField.callableParameters, fieldDeclarator.callableType)
					If fieldArrayCallable Then ApplyCallableParameterNames(irField.arrayCallableParameters, fieldDeclarator.callableType)
				End If
				If staticArrayType Then
					irField.isStaticArray = True
					irField.staticArrayElementType = TypeName(fieldElementType)
					irField.staticArrayLength = staticArrayType.length
					If nestedStruct Then irField.staticArrayStructId = nestedStruct.structId
					If nestedImportedStruct Then irField.staticArrayImportedStructId = nestedImportedStruct.importedStructId
				Else
					If nestedStruct Then irField.structId = nestedStruct.structId
					If nestedImportedStruct Then irField.importedStructId = nestedImportedStruct.importedStructId
				End If
				irField.visibility = member.visibility
				irField.isReadOnly = member.isReadOnly
				irField.source = SourceOf(member.declaration)
				irField.metadata = MetadataOf(member)
				If Not staticArrayType And IsManagedReferenceType(member.declaredType) Then irStruct.containsManagedReferences = True
				If staticArrayType And IsManagedReferenceType(fieldElementType) Then irStruct.containsManagedReferences = True
				If nestedStruct And nestedStruct.containsManagedReferences Then irStruct.containsManagedReferences = True
				If nestedImportedStruct And nestedImportedStruct.containsManagedReferences Then irStruct.containsManagedReferences = True
				structFieldsBySymbol.Insert(member, irField)
				irStruct.fields :+ [irField]
			Next
		End If
		visitingStructLayouts.Remove(symbol)
		completedStructLayouts.Insert(symbol, symbol)
	End Method

	Method BuildClassShells()
		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return
		classSymbols = New TSymbol[0]
		CollectSourceClassSymbols(analysis.model.globalScope)
		For Local symbol:TSymbol = EachIn classSymbols
			If Not symbol Or symbol.kind <> SYMBOL_TYPE Or symbol.isImported Then Continue
			Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(symbol.declaration)
			If Not declaration Then Continue
			If Not IsSimpleObjectType(symbol, declaration) Then Continue
			Local irClass:TCompilerIrClass = New TCompilerIrClass
			irClass.classId = "cls" + nextClassId
			nextClassId :+ 1
			irClass.name = symbol.name
			Local genericArgumentAbi:String
			If genericPlan Then genericArgumentAbi = String(genericPlan.runtimeArgumentSymbols.ValueForKey(symbol))
			irClass.hasStableLocalAbi = (directMethodLayoutSymbols.Contains(symbol) Or genericArgumentAbi.length) And Not (analysis.model.moduleName.length And symbol.visibility = VISIBILITY_PUBLIC)
			If irClass.hasStableLocalAbi Then
				If genericArgumentAbi.length Then irClass.abiName = genericArgumentAbi Else irClass.abiName = TCompilerDirectMethodAbi.OwnerAbiName(analysis.model, symbol)
			Else
				irClass.abiName = TCompilerAbiNamer.ClassName(analysis.model, symbol, irClass.classId)
			End If
			irClass.semanticType = TypeName(symbol.declaredType)
			irClass.visibility = symbol.visibility
			irClass.isPublished = analysis.model.moduleName.length And symbol.visibility = VISIBILITY_PUBLIC
			irClass.isAbstract = analysis.model.IsAbstractType(symbol)
			irClass.isFinal = TypeDeclarationIsFinal(declaration)
			irClass.source = SourceOf(declaration)
			irClass.metadata = MetadataOf(symbol)
			If declaration.header Then
				For Local implementedType:TTypeReferenceSyntax = EachIn declaration.header.implementedTypes
					Local implementedInterface:TCompilerIrInterface = InterfaceForType(analysis.model.TypeOf(implementedType))
					If implementedInterface Then irClass.declaredInterfaceIds :+ [implementedInterface.interfaceId]
				Next
			End If
			classesBySymbol.Insert(symbol, irClass)
			result.classes :+ [irClass]
		Next
		For Local symbol:TSymbol = EachIn classSymbols
			Local irClass:TCompilerIrClass = TCompilerIrClass(classesBySymbol.ValueForKey(symbol))
			If Not irClass Then Continue
			Local baseType:TSemanticType = ExplicitBaseType(symbol)
			Local namedBase:TNamedSemanticType = TNamedSemanticType(baseType)
			Local baseSymbol:TSymbol
			If namedBase Then baseSymbol = namedBase.symbol
			Local baseClass:TCompilerIrClass
			If baseSymbol Then baseClass = TCompilerIrClass(classesBySymbol.ValueForKey(baseSymbol))
			If baseClass Then
				irClass.baseClassId = baseClass.classId
			Else If baseType Then
				Local importedBase:TCompilerIrImportedClass = ImportedClassForType(baseType)
				If importedBase Then irClass.baseImportedClassId = importedBase.importedClassId
			End If
		Next
		NormalizeImportedClassInheritance()
		' Complete layouts only after every class identity exists. Recursive
		' completion makes inheritance independent of declaration order.
		For Local symbol:TSymbol = EachIn classSymbols
			If classesBySymbol.Contains(symbol) Then CompleteClassLayout(symbol)
		Next
		OrderClassesBaseFirst()
	End Method

	Method NormalizeImportedClassInheritance()
		Local completed:TMap = New TMap
		Local visiting:TMap = New TMap
		For Local importedClass:TCompilerIrImportedClass = EachIn result.importedClasses
			NormalizeImportedClassInheritanceFor(importedClass, completed, visiting)
		Next
	End Method

	Method NormalizeImportedClassInheritanceFor(importedClass:TCompilerIrImportedClass, completed:TMap, visiting:TMap)
		If Not importedClass Or completed.Contains(importedClass.importedClassId) Then Return
		If visiting.Contains(importedClass.importedClassId) Then Return
		visiting.Insert(importedClass.importedClassId, importedClass)
		Local importedBase:TCompilerIrImportedClass = ImportedClassById(importedClass.baseImportedClassId)
		If importedBase Then NormalizeImportedClassInheritanceFor(importedBase, completed, visiting)
		If importedBase Then
			' Canonical specializations already carry the flattened field layout,
			' including fields whose declaring ordinary base has no generic IR id.
			If Not importedClass.isGenericSpecialization Then
				Local normalizedFields:TCompilerIrImportedField[] = New TCompilerIrImportedField[0]
				For Local inheritedField:TCompilerIrImportedField = EachIn importedBase.fields
					normalizedFields :+ [inheritedField]
				Next
				For Local declaredField:TCompilerIrImportedField = EachIn importedClass.fields
					If declaredField.declaringImportedClassId = importedClass.importedClassId Then normalizedFields :+ [declaredField]
				Next
				importedClass.fields = normalizedFields
			End If

			Local normalizedSlots:TCompilerIrClassFunctionSlot[] = New TCompilerIrClassFunctionSlot[0]
			For Local inheritedSlot:TCompilerIrClassFunctionSlot = EachIn importedBase.functionSlots
				normalizedSlots :+ [CloneClassSlot(inheritedSlot)]
			Next
			For Local declaredSlot:TCompilerIrClassFunctionSlot = EachIn importedClass.functionSlots
				' An overriding method keeps the original declaring slot identity but
				' changes the receiver class to the derived imported layout.
				If declaredSlot.declaringImportedClassId <> importedClass.importedClassId And declaredSlot.receiverImportedClassId <> importedClass.importedClassId Then Continue
				Local replaced:Int
				For Local slotIndex:Int = 0 Until normalizedSlots.length
					If normalizedSlots[slotIndex].dispatchKey = declaredSlot.dispatchKey Then
						normalizedSlots[slotIndex] = declaredSlot
						replaced = True
						Exit
					End If
				Next
				If Not replaced Then normalizedSlots :+ [declaredSlot]
			Next
			importedClass.functionSlots = normalizedSlots
			If importedBase.hasManagedFields Then importedClass.hasManagedFields = True
			If Not importedClass.destructorFunctionId.length Then importedClass.destructorFunctionId = importedBase.destructorFunctionId
			If Not importedClass.toStringFunctionId.length Then importedClass.toStringFunctionId = importedBase.toStringFunctionId
			If Not importedClass.compareFunctionId.length Then importedClass.compareFunctionId = importedBase.compareFunctionId
			If Not importedClass.sendMessageFunctionId.length Then importedClass.sendMessageFunctionId = importedBase.sendMessageFunctionId
			If Not importedClass.hashCodeFunctionId.length Then importedClass.hashCodeFunctionId = importedBase.hashCodeFunctionId
			If Not importedClass.equalsFunctionId.length Then importedClass.equalsFunctionId = importedBase.equalsFunctionId
		End If
		visiting.Remove(importedClass.importedClassId)
		completed.Insert(importedClass.importedClassId, importedClass)
	End Method

	Method CollectSourceClassSymbols(scope:TScope)
		If Not scope Then Return
		For Local symbol:TSymbol = EachIn scope.declaredSymbols
			If Not symbol Or symbol.isImported Then Continue
			If symbol.kind = SYMBOL_TYPE Then classSymbols :+ [symbol]
			' Nested declarations live in the owning Type/Struct member scope.
			' Do not descend through routine scopes: local routines are handled
			' separately and BlitzMax nested Types are owner declarations.
			If (symbol.kind = SYMBOL_TYPE Or symbol.kind = SYMBOL_STRUCT) And symbol.memberScope Then
				CollectSourceClassSymbols(symbol.memberScope)
			End If
		Next
	End Method

	Method OrderClassesBaseFirst()
		Local ordered:TCompilerIrClass[] = New TCompilerIrClass[0]
		Local added:TMap = New TMap
		For Local irClass:TCompilerIrClass = EachIn result.classes
			AppendClassBaseFirst(irClass, ordered, added)
		Next
		result.classes = ordered
	End Method

	Method AppendClassBaseFirst(irClass:TCompilerIrClass, ordered:TCompilerIrClass[] Var, added:TMap)
		If Not irClass Or added.Contains(irClass.classId) Then Return
		If irClass.baseClassId.length Then AppendClassBaseFirst(ClassById(irClass.baseClassId), ordered, added)
		added.Insert(irClass.classId, irClass)
		ordered :+ [irClass]
	End Method

	Method CompleteClassLayout(symbol:TSymbol)
		If completedClassLayouts.Contains(symbol) Then Return
		Local irClass:TCompilerIrClass = TCompilerIrClass(classesBySymbol.ValueForKey(symbol))
		If Not irClass Then Return
		Local baseSymbol:TSymbol = ExplicitBaseSymbol(symbol)
		Local baseClass:TCompilerIrClass
		If baseSymbol Then baseClass = TCompilerIrClass(classesBySymbol.ValueForKey(baseSymbol))
		If baseClass Then
			CompleteClassLayout(baseSymbol)
			For Local inherited:TCompilerIrClassField = EachIn baseClass.fields
				irClass.fields :+ [inherited]
			Next
			irClass.hasManagedFields = baseClass.hasManagedFields
		Else If irClass.baseImportedClassId.length Then
			Local importedBase:TCompilerIrImportedClass = ImportedClassById(irClass.baseImportedClassId)
			If importedBase Then
				For Local importedField:TCompilerIrImportedField = EachIn importedBase.fields
					Local inheritedField:TCompilerIrClassField = New TCompilerIrClassField
					inheritedField.fieldId = "base_" + importedField.fieldId
					inheritedField.declaringClassId = irClass.classId
					inheritedField.declaringImportedClassId = importedField.declaringImportedClassId
					inheritedField.name = importedField.name
					inheritedField.abiName = importedField.abiName
					inheritedField.semanticType = importedField.semanticType
					inheritedField.isStaticArray = importedField.isStaticArray
					inheritedField.staticArrayElementType = importedField.staticArrayElementType
					inheritedField.staticArrayStructId = importedField.staticArrayStructId
					inheritedField.staticArrayImportedStructId = importedField.staticArrayImportedStructId
					inheritedField.staticArrayLength = importedField.staticArrayLength
					inheritedField.callableReturnType = importedField.callableReturnType
					inheritedField.callableParameters = importedField.callableParameters
					inheritedField.callableCallingConvention = importedField.callableCallingConvention
					inheritedField.visibility = importedField.visibility
					inheritedField.isReadOnly = importedField.isReadOnly
					inheritedField.source = importedField.source
					inheritedField.metadata = importedField.metadata
					irClass.fields :+ [inheritedField]
				Next
				irClass.hasManagedFields = importedBase.hasManagedFields
			End If
		End If
		irClass.declaredFieldStart = irClass.fields.length
		If symbol.memberScope Then
				For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
					If Not member Or member.kind <> SYMBOL_FIELD Then Continue
					Local staticArrayType:TStaticArraySemanticType = TStaticArraySemanticType(member.declaredType)
					If Not IsSupportedClassFieldType(member.declaredType) And Not IsSupportedStaticArrayType(staticArrayType) Then
						AddUnsupported("BMXC1144", TBccMessages.IrLoweringTypeFieldTypeOutsideObjectLayoutSlice(TypeName(member.declaredType)), member.declaration)
						Continue
					End If
					Local staticElementStruct:TCompilerIrStruct
					Local staticElementImportedStruct:TCompilerIrImportedStruct
					Local fieldStruct:TCompilerIrStruct = StructForType(member.declaredType)
					If irClass.isPublished And fieldStruct Then ExposeStructLayout(fieldStruct)
					If staticArrayType Then
						staticElementStruct = StructForType(staticArrayType.elementType)
						staticElementImportedStruct = ImportedStructForType(staticArrayType.elementType)
						If irClass.isPublished And staticElementStruct Then ExposeStructLayout(staticElementStruct)
						If staticElementImportedStruct And Not ImportedStructHasDefaultHelper(staticElementImportedStruct) Then
							AddUnsupported("BMXC1021", TBccMessages.IrLoweringImportedStructStaticArrayTypeFieldElementHelperMissing(TypeName(staticArrayType.elementType)), member.declaration)
							Continue
						End If
					End If
					Local irField:TCompilerIrClassField = New TCompilerIrClassField
					irField.fieldId = "f" + irClass.declaredFieldCount
					irField.declaringClassId = irClass.classId
					irField.name = member.name
					If irClass.isPublished Or irClass.hasStableLocalAbi Then irField.abiName = TCompilerAbiNamer.FieldName(irClass.abiName, member.name)
					irField.semanticType = TypeName(member.declaredType)
					If staticArrayType Then
						irField.isStaticArray = True
						irField.staticArrayElementType = TypeName(staticArrayType.elementType)
						irField.staticArrayLength = staticArrayType.length
						If staticElementStruct Then irField.staticArrayStructId = staticElementStruct.structId
						If staticElementImportedStruct Then irField.staticArrayImportedStructId = staticElementImportedStruct.importedStructId
					End If
					Local callableType:TCallableSemanticType = TCallableSemanticType(member.declaredType)
					If callableType Then
						irField.callableReturnType = TypeName(callableType.returnType)
						irField.callableParameters = CallableParameters(callableType)
						irField.callableCallingConvention = callableType.callingConvention
					End If
					Local fieldArrayType:TArraySemanticType = TArraySemanticType(member.declaredType)
					Local fieldArrayCallable:TCallableSemanticType
					If fieldArrayType Then fieldArrayCallable = TCallableSemanticType(fieldArrayType.elementType)
					If fieldArrayCallable Then
						irField.arrayCallableReturnType = TypeName(fieldArrayCallable.returnType)
						irField.arrayCallableParameters = CallableParameters(fieldArrayCallable)
						irField.arrayCallableCallingConvention = fieldArrayCallable.callingConvention
						irField.arrayCallableRank = fieldArrayType.rank
					End If
					Local fieldDeclarator:TVariableDeclaratorSyntax = TVariableDeclaratorSyntax(member.declaration)
					If fieldDeclarator And fieldDeclarator.callableType Then
						If callableType Then ApplyCallableParameterNames(irField.callableParameters, fieldDeclarator.callableType)
						If fieldArrayCallable Then ApplyCallableParameterNames(irField.arrayCallableParameters, fieldDeclarator.callableType)
					End If
					irField.visibility = member.visibility
					irField.isReadOnly = member.isReadOnly
					irField.source = SourceOf(member.declaration)
					irField.metadata = MetadataOf(member)
					If IsManagedValueType(member.declaredType) Then irClass.hasManagedFields = True
					If staticArrayType And IsManagedReferenceType(staticArrayType.elementType) Then irClass.hasManagedFields = True
					If staticElementStruct And staticElementStruct.containsManagedReferences Then irClass.hasManagedFields = True
					If staticElementImportedStruct And staticElementImportedStruct.containsManagedReferences Then irClass.hasManagedFields = True
					fieldsBySymbol.Insert(member, irField)
					irClass.fields :+ [irField]
					irClass.declaredFieldCount :+ 1
				Next
		End If
		completedClassLayouts.Insert(symbol, symbol)
	End Method

	Method IsSimpleObjectType:Int(symbol:TSymbol, declaration:TTypeDeclarationSyntax)
		If Not declaration.header Then Return True
		If declaration.header.genericParameters.length Then
			If genericPlan And genericPlan.specializedSourceSymbols.Contains(symbol) Then Return False
			AddUnsupported("BMXC1140", TBccMessages.IrLoweringGenericTypeRequiresCanonicalSpecialization(), declaration)
			Return False
		End If
		For Local implementedType:TTypeReferenceSyntax = EachIn declaration.header.implementedTypes
			Local named:TNamedSemanticType = TNamedSemanticType(analysis.model.TypeOf(implementedType))
			If Not named Or Not named.symbol Or Not InterfaceForType(named) Then
				AddUnsupported("BMXC1141", TBccMessages.IrLoweringInterfaceImplementationRequiresPublishedAbi(), implementedType)
				Return False
			End If
		Next
		If declaration.header.extendsTypes.length Then
			Local baseType:TSemanticType = ExplicitBaseType(symbol)
			' Object is the runtime root and has no separate class layout to import.
			If IsBuiltinObjectType(baseType) Then Return True
			Local namedBase:TNamedSemanticType = TNamedSemanticType(baseType)
			Local baseSymbol:TSymbol
			If namedBase Then baseSymbol = namedBase.symbol
			If Not baseSymbol Or baseSymbol.kind <> SYMBOL_TYPE Then
				AddUnsupported("BMXC1141", TBccMessages.IrLoweringTypeInheritanceRequiresResolvedBase(), declaration.header.extendsTypes[0])
				Return False
			End If
			If baseSymbol.isImported Or baseSymbol.genericArity > 0 Then
				Local importedBase:TCompilerIrImportedClass = ImportedClassForType(baseType)
				If Not importedBase Then
					AddUnsupported("BMXC1141", TBccMessages.IrLoweringImportedTypeInheritanceRequiresPublishedAbiRecord(), declaration.header.extendsTypes[0])
					Return False
				End If
			End If
		End If
		' A Type that inherits an abstract obligation remains abstract even when
		' its own declaration does not repeat the Abstract modifier. BlitzMax
		' permits such intermediate Types; construction is rejected by the
		' semantic model until a derived Type completes every obligation.
		Return True
	End Method

	Method InitializeDocuments()
		If Not analysis Then Return
		If analysis.snapshot Then
			documents = analysis.snapshot.documents
		Else If analysis.syntaxTree Then
			Local document:TSourceDocumentModel = New TSourceDocumentModel
			document.path = analysis.syntaxTree.source.path
			document.tree = analysis.syntaxTree
			document.isRoot = True
			documents = [document]
		End If
		navigators = New TSyntaxNavigator[documents.length]
		For Local index:Int = 0 Until documents.length
			If documents[index] And documents[index].tree Then navigators[index] = TSyntaxNavigator.Create(documents[index].tree)
		Next
	End Method

	Method BuildFunctionShells()
		Local globalFunction:TCompilerIrFunction = New TCompilerIrFunction
		globalFunction.functionId = "main"
		globalFunction.name = "$main"
		' The module body is the production-compatible Int entry routine. This
		' permits top-level Return and gives Strict's bare Return its zero value.
		globalFunction.returnType = "Int"
		globalFunction.isGlobalEntry = True
		If analysis And analysis.syntaxTree Then globalFunction.source = SourceOf(analysis.syntaxTree.root)
		ApplyInstrumentation(globalFunction, Null)
		result.functions :+ [globalFunction]

		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return
		For Local symbol:TSymbol = EachIn analysis.model.globalScope.declaredSymbols
			If symbol.kind = SYMBOL_ROUTINE Then
				If GenericRoutineTemplatePlanned(symbol) Then Continue
				BuildRoutineShell(symbol, Null)
			End If
		Next
		For Local symbol:TSymbol = EachIn classSymbols
			If classesBySymbol.Contains(symbol) Then CompleteClassRoutines(symbol)
		Next
		For Local symbol:TSymbol = EachIn interfaceSymbols
			BuildInterfaceDefaultRoutineShells(symbol)
		Next
		For Local symbol:TSymbol = EachIn analysis.model.globalScope.declaredSymbols
			Local ownerStruct:TCompilerIrStruct = TCompilerIrStruct(structsBySymbol.ValueForKey(symbol))
			If Not ownerStruct Or Not symbol.memberScope Then Continue
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If member.kind = SYMBOL_ROUTINE Then BuildRoutineShell(member, Null, Null, ownerStruct)
			Next
		Next
		BuildFunctionLiteralShells(analysis.model.globalScope)
	End Method

	Method BuildClosureCapturePlans()
		For Local literalSymbol:TSymbol = EachIn routineSymbols
			Local literalSyntax:TFunctionLiteralExpressionSyntax = TFunctionLiteralExpressionSyntax(literalSymbol.declaration)
			If Not literalSyntax Then Continue
			Local boundLiteral:TBoundFunctionLiteralExpression = TBoundFunctionLiteralExpression(analysis.model.BoundExpression(literalSyntax))
			If Not boundLiteral Or (Not boundLiteral.captures.length And Not boundLiteral.capturesSelf) Then Continue
			Local ownerSymbol:TSymbol = ContainingRoutineSymbol(literalSymbol)
			If ownerSymbol And ownerSymbol.genericArity Then
				AddUnsupported("BMXC1247", TBccMessages.IrLoweringCapturingClosureInGenericRoutineUnsupported(), literalSyntax)
				Continue
			End If
			Local ownerPlan:TCompilerClosureCapturePlan = CaptureOwnerPlan(ownerSymbol)
			Local literalPlan:TCompilerClosureCapturePlan = ownerPlan
			If boundLiteral.capturesSelf Then
				If IsInstanceMethodSymbol(ownerSymbol) Then
					If ownerPlan.capturesSelf And ownerPlan.selfType And boundLiteral.capturedSelfType And TypeName(ownerPlan.selfType) <> TypeName(boundLiteral.capturedSelfType) Then
						AddUnsupported("BMXC1248", TBccMessages.IrLoweringSiblingClosuresCapturedSelfTypeMismatch(), literalSyntax)
					Else
						ownerPlan.capturesSelf = True
						ownerPlan.selfType = boundLiteral.capturedSelfType
					End If
				Else
					ownerPlan.needsParent = True
				End If
			End If
			For Local captured:TSymbol = EachIn boundLiteral.captures
				If Not captured Then Continue
				If ContainingRoutineSymbol(captured) <> ownerSymbol Then
					ownerPlan.needsParent = True
					Continue
				End If
				Local plan:TCompilerClosureCapturePlan = CaptureStoragePlan(ownerSymbol, captured.containingScope)
				If plan.activationScoped And (Not literalPlan.activationScoped Or ScopeIsWithin(plan.storageScope, literalPlan.storageScope)) Then literalPlan = plan
				If plan.fieldsBySymbol.Contains(captured) Then Continue
				If Not IsSupportedClassFieldType(captured.declaredType) Then
					AddUnsupported("BMXC1248", TBccMessages.IrLoweringCapturedValueEnvironmentTypeUnsupported(captured.name, TypeName(captured.declaredType)), captured.declaration)
					Continue
				End If
				plan.captures :+ [captured]
				' A temporary marker reserves deterministic first-use order until
				' the environment layout is synthesized below.
				plan.fieldsBySymbol.Insert(captured, captured)
				closureCapturePlansBySymbol.Insert(captured, plan)
			Next
			closureCapturePlansByLiteral.Insert(literalSymbol, literalPlan)
		Next

		For Local plan:TCompilerClosureCapturePlan = EachIn closureCapturePlans
			If plan.activationScoped Then
				Local parentScope:TScope = plan.storageScope.parent
				While parentScope
					Local parentPlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByScope.ValueForKey(parentScope))
					If parentPlan Then plan.parentPlan = parentPlan; Exit
					If parentScope.kind = SCOPE_ROUTINE Then Exit
					parentScope = parentScope.parent
				Wend
				If Not plan.parentPlan Then
					Local routinePlan:TCompilerClosureCapturePlan = CaptureOwnerPlan(plan.ownerSymbol)
					If PlanRequiresEnvironment(routinePlan) Then plan.parentPlan = routinePlan
				End If
			Else If plan.needsParent Then
				plan.parentPlan = TCompilerClosureCapturePlan(closureCapturePlansByLiteral.ValueForKey(plan.ownerSymbol))
				If Not plan.parentPlan Then AddUnsupported("BMXC1248", TBccMessages.IrLoweringNestedClosureEnclosingEnvironmentPlanMissing(), plan.ownerSymbol.declaration)
			End If
		Next

		' Publish every environment identity before laying out parent fields so
		' nested plans may refer to their enclosing managed environment regardless
		' of source traversal order.
		For Local plan:TCompilerClosureCapturePlan = EachIn closureCapturePlans
			Local ownerRoutine:TCompilerIrFunction = CaptureOwnerRoutine(plan)
			If Not ownerRoutine Or Not PlanRequiresEnvironment(plan) Then Continue
			Local environmentSuffix:String
			If plan.activationScoped And plan.storageScope And plan.storageScope.syntax Then
				If plan.catchScoped Then environmentSuffix = "_catch_" + plan.storageScope.syntax.span.start Else environmentSuffix = "_loop_" + plan.storageScope.syntax.span.start
			End If
			Local environmentClass:TCompilerIrClass = New TCompilerIrClass
			environmentClass.classId = "cls" + nextClassId
			nextClassId :+ 1
			environmentClass.name = "$ClosureEnvironment_" + ownerRoutine.functionId + environmentSuffix
			environmentClass.semanticType = environmentClass.name
			environmentClass.visibility = VISIBILITY_PRIVATE
			environmentClass.source = ownerRoutine.source
			environmentClass.declaredFieldCount = plan.captures.length + plan.capturesSelf + (plan.parentPlan <> Null)
			plan.environmentClass = environmentClass
			plan.environmentSymbolId = ownerRoutine.functionId + "_closure_environment" + environmentSuffix
			result.classes :+ [environmentClass]
		Next

		For Local plan:TCompilerClosureCapturePlan = EachIn closureCapturePlans
			Local ownerRoutine:TCompilerIrFunction = CaptureOwnerRoutine(plan)
			Local environmentClass:TCompilerIrClass = plan.environmentClass
			If Not ownerRoutine Or Not environmentClass Then Continue
			plan.fieldsBySymbol = New TMap
			Local captureIndex:Int
			If plan.parentPlan Then
				If Not plan.parentPlan.environmentClass Then
					AddUnsupported("BMXC1248", TBccMessages.IrLoweringNestedClosureParentEnvironmentLayoutMissing(), plan.ownerSymbol.declaration)
					Continue
				End If
				plan.parentField = New TCompilerIrClassField
				plan.parentField.fieldId = "capture" + captureIndex
				plan.parentField.declaringClassId = environmentClass.classId
				plan.parentField.name = "$Parent"
				plan.parentField.semanticType = plan.parentPlan.environmentClass.semanticType
				plan.parentField.visibility = VISIBILITY_PRIVATE
				plan.parentField.source = ownerRoutine.source
				environmentClass.hasManagedFields = True
				environmentClass.fields :+ [plan.parentField]
				captureIndex :+ 1
			End If
			If plan.capturesSelf Then
				If Not plan.selfType Or Not IsSupportedClassFieldType(plan.selfType) Then
					AddUnsupported("BMXC1248", TBccMessages.IrLoweringCapturedSelfEnvironmentTypeUnsupported(), plan.ownerSymbol.declaration)
					Continue
				End If
				plan.selfField = New TCompilerIrClassField
				plan.selfField.fieldId = "capture" + captureIndex
				plan.selfField.declaringClassId = environmentClass.classId
				plan.selfField.name = "Self"
				plan.selfField.semanticType = TypeName(plan.selfType)
				plan.selfField.visibility = VISIBILITY_PRIVATE
				plan.selfField.source = ownerRoutine.source
				environmentClass.hasManagedFields = True
				environmentClass.fields :+ [plan.selfField]
				captureIndex :+ 1
			End If
			For Local index:Int = 0 Until plan.captures.length
				Local captured:TSymbol = plan.captures[index]
				Local captureField:TCompilerIrClassField = New TCompilerIrClassField
				captureField.fieldId = "capture" + captureIndex
				captureField.declaringClassId = environmentClass.classId
				captureField.name = captured.name
				captureField.semanticType = TypeName(captured.declaredType)
				captureField.visibility = VISIBILITY_PRIVATE
				captureField.source = SourceOf(captured.declaration)
				If IsManagedValueType(captured.declaredType) Then environmentClass.hasManagedFields = True
				environmentClass.fields :+ [captureField]
				plan.fieldsBySymbol.Insert(captured, captureField)
				captureIndex :+ 1
			Next
		Next
	End Method

	Method CaptureOwnerPlan:TCompilerClosureCapturePlan(ownerSymbol:TSymbol)
		If Not ownerSymbol Then
			If moduleClosureCapturePlan Then Return moduleClosureCapturePlan
			moduleClosureCapturePlan = New TCompilerClosureCapturePlan
			closureCapturePlans :+ [moduleClosureCapturePlan]
			Return moduleClosureCapturePlan
		End If
		Local plan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByOwner.ValueForKey(ownerSymbol))
		If plan Then Return plan
		plan = New TCompilerClosureCapturePlan
		plan.ownerSymbol = ownerSymbol
		closureCapturePlansByOwner.Insert(ownerSymbol, plan)
		closureCapturePlans :+ [plan]
		Return plan
	End Method

	Method CaptureOwnerRoutine:TCompilerIrFunction(plan:TCompilerClosureCapturePlan)
		If Not plan Then Return Null
		If plan.ownerSymbol Then Return TCompilerIrFunction(functionsBySymbol.ValueForKey(plan.ownerSymbol))
		If result And result.functions.length Then Return result.functions[0]
		Return Null
	End Method

	Method CaptureStoragePlan:TCompilerClosureCapturePlan(ownerSymbol:TSymbol, scope:TScope)
		Local activationScope:TScope = scope
		While activationScope And activationScope.kind <> SCOPE_ROUTINE
			If activationScope.kind = SCOPE_LOOP Or activationScope.kind = SCOPE_CATCH Then Exit
			activationScope = activationScope.parent
		Wend
		If Not activationScope Or (activationScope.kind <> SCOPE_LOOP And activationScope.kind <> SCOPE_CATCH) Then Return CaptureOwnerPlan(ownerSymbol)
		Local plan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByScope.ValueForKey(activationScope))
		If plan Then Return plan
		plan = New TCompilerClosureCapturePlan
		plan.ownerSymbol = ownerSymbol
		plan.storageScope = activationScope
		plan.activationScoped = True
		plan.iterationScoped = activationScope.kind = SCOPE_LOOP
		plan.catchScoped = activationScope.kind = SCOPE_CATCH
		closureCapturePlansByScope.Insert(activationScope, plan)
		closureCapturePlans :+ [plan]
		Return plan
	End Method

	Function PlanRequiresEnvironment:Int(plan:TCompilerClosureCapturePlan)
		Return plan And (plan.captures.length Or plan.capturesSelf Or plan.parentPlan)
	End Function

	Function ScopeIsWithin:Int(scope:TScope, ancestor:TScope)
		While scope
			If scope = ancestor Then Return True
			scope = scope.parent
		Wend
		Return False
	End Function

	Function ContainingRoutineSymbol:TSymbol(symbol:TSymbol)
		If Not symbol Then Return Null
		Local scope:TScope = symbol.containingScope
		While scope
			If scope.owner And scope.owner <> symbol And scope.owner.kind = SYMBOL_ROUTINE Then Return scope.owner
			scope = scope.parent
		Wend
		Return Null
	End Function

	Method BuildInterfaceDefaultRoutineShells(symbol:TSymbol)
		If Not symbol Or symbol.isImported Or Not symbol.memberScope Then Return
		Local irInterface:TCompilerIrInterface = TCompilerIrInterface(interfacesBySymbol.ValueForKey(symbol))
		Local methodMap:TMap
		If irInterface Then methodMap = TMap(interfaceMethodsByInterface.ValueForKey(irInterface))
		For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
			If member.kind <> SYMBOL_ROUTINE Or member.interfaceMethodKind <> INTERFACE_METHOD_DEFAULT Then Continue
			BuildRoutineShell(member, Null)
			Local routine:TCompilerIrFunction = TCompilerIrFunction(functionsBySymbol.ValueForKey(member))
			If Not routine Then Continue
			If irInterface Then routine.ownerInterfaceId = irInterface.interfaceId
			Local interfaceMethod:TCompilerIrInterfaceMethod
			If methodMap Then interfaceMethod = TCompilerIrInterfaceMethod(methodMap.ValueForKey(member))
			If interfaceMethod Then interfaceMethod.defaultFunctionId = routine.functionId
		Next
	End Method

	Method GenericRoutineTemplatePlanned:Int(symbol:TSymbol)
		If Not symbol Or Not genericPlan Or symbol.genericArity <= 0 Then Return False
		If genericPlan.specializedSourceSymbols.Contains(symbol) Then Return True
		For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
			If Not unit Or Not unit.ir Or Not unit.ir.isRoutine Then Continue
			If unit.specialization.artifact.identity.qualifiedName.ToLower() = symbol.QualifiedName().ToLower() Or unit.specialization.artifact.identity.qualifiedName.ToLower() = symbol.name.ToLower() Then Return True
		Next
		Return False
	End Method

	Method BuildInterfaceImplementations()
		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return
		For Local symbol:TSymbol = EachIn classSymbols
			Local irClass:TCompilerIrClass = TCompilerIrClass(classesBySymbol.ValueForKey(symbol))
			If Not irClass Then Continue
			Local implementedInterfaces:TCompilerIrInterface[] = New TCompilerIrInterface[0]
			CollectImplementedInterfaceRecords(symbol, implementedInterfaces, New TMap)
			For Local irInterface:TCompilerIrInterface = EachIn implementedInterfaces
				Local implementation:TCompilerIrInterfaceImplementation = New TCompilerIrInterfaceImplementation
				implementation.interfaceId = irInterface.interfaceId
				implementation.slots = New TCompilerIrInterfaceImplementationSlot[irInterface.methods.length]
				For Local index:Int = 0 Until irInterface.methods.length
					Local requirement:TSymbol = TSymbol(interfaceMethodSymbols.ValueForKey(irInterface.methods[index]))
					Local routine:TSymbol
					If requirement Then
						Local namedInterface:TNamedSemanticType = InterfaceSemanticTypeForSymbol(symbol, irInterface)
						If namedInterface Then routine = FindInterfaceImplementation(symbol, requirement, namedInterface)
					End If
					If Not routine Then routine = FindConcreteInterfaceImplementation(symbol, irInterface.methods[index])
					Local target:TCompilerIrFunction
					If routine Then target = TCompilerIrFunction(functionsBySymbol.ValueForKey(routine))
					Local targetAbiName:String
					If routine And Not target And routine.isImported Then
						Local importedTarget:TCompilerIrImportedMethod = ImportedMethod(routine, symbol.declaration)
						If importedTarget Then targetAbiName = importedTarget.implementationAbiName
					End If
					If Not target And requirement And requirement.interfaceMethodKind = INTERFACE_METHOD_DEFAULT Then target = TCompilerIrFunction(functionsBySymbol.ValueForKey(requirement))
					If Not target And irInterface.methods[index].defaultFunctionId.length Then target = FunctionById(irInterface.methods[index].defaultFunctionId)
					If Not target And irClass.isAbstract Then
						Local abstractSlot:TCompilerIrClassFunctionSlot = ClassRequirementSlot(irClass, requirement)
						If abstractSlot Then target = FunctionById(abstractSlot.functionId)
					End If
					If Not target And Not targetAbiName.length And Not irInterface.methods[index].defaultImplementationAbiName.length Then
						AddUnsupported("BMXC1164", TBccMessages.IrLoweringInterfaceMethodImplementationMissing(irInterface.name, irInterface.methods[index].name), symbol.declaration)
						Continue
					End If
					Local slot:TCompilerIrInterfaceImplementationSlot = New TCompilerIrInterfaceImplementationSlot
					slot.interfaceSlotId = irInterface.methods[index].slotId
					If target Then
						slot.functionId = target.functionId
						slot.receiverClassId = target.ownerClassId
					Else If targetAbiName.length Then
						slot.functionAbiName = targetAbiName
					Else
						slot.functionAbiName = irInterface.methods[index].defaultImplementationAbiName
					End If
					implementation.slots[index] = slot
				Next
				irClass.interfaceImplementations :+ [implementation]
			Next
		Next
	End Method

	Method CollectImplementedInterfaceRecords(typeSymbol:TSymbol, interfaces:TCompilerIrInterface[] Var, seen:TMap)
		If Not typeSymbol Then Return
		Local irClass:TCompilerIrClass = TCompilerIrClass(classesBySymbol.ValueForKey(typeSymbol))
		If irClass And irClass.baseImportedClassId.length Then
			CollectImportedClassInterfaceRecords(ImportedClassById(irClass.baseImportedClassId), interfaces, seen, New TMap)
		End If
		Local baseSymbol:TSymbol = ExplicitBaseSymbol(typeSymbol)
		' An imported base can own the Interface contract while this source unit
		' supplies an override. The derived class still needs its own rebuilt
		' Interface table so dispatch reaches that local override.
		If baseSymbol Then CollectImplementedInterfaceRecords(baseSymbol, interfaces, seen)
		Local info:TTypeInheritanceInfo = analysis.model.InheritanceInfo(typeSymbol)
		If Not info Then Return
		For Local edge:TInheritanceEdge = EachIn info.interfaceEdges
			AppendImplementedInterfaceRecord(InterfaceForType(edge.semanticType), interfaces, seen)
		Next
	End Method

	Method CollectImportedClassInterfaceRecords(importedClass:TCompilerIrImportedClass, interfaces:TCompilerIrInterface[] Var, seen:TMap, visitedClasses:TMap)
		If Not importedClass Or visitedClasses.Contains(importedClass.importedClassId) Then Return
		visitedClasses.Insert(importedClass.importedClassId, importedClass)
		If importedClass.baseImportedClassId.length Then CollectImportedClassInterfaceRecords(ImportedClassById(importedClass.baseImportedClassId), interfaces, seen, visitedClasses)
		For Local interfaceId:String = EachIn importedClass.implementedInterfaceIds
			AppendImplementedInterfaceRecord(InterfaceById(interfaceId), interfaces, seen)
		Next
	End Method

	Method AppendImplementedInterfaceRecord(irInterface:TCompilerIrInterface, interfaces:TCompilerIrInterface[] Var, seen:TMap)
		If Not irInterface Or seen.Contains(irInterface.interfaceId) Then Return
		For Local baseInterfaceId:String = EachIn irInterface.baseInterfaceIds
			AppendImplementedInterfaceRecord(InterfaceById(baseInterfaceId), interfaces, seen)
		Next
		seen.Insert(irInterface.interfaceId, irInterface)
		interfaces :+ [irInterface]
	End Method

	Method InterfaceSemanticTypeForSymbol:TNamedSemanticType(typeSymbol:TSymbol, irInterface:TCompilerIrInterface)
		If Not typeSymbol Or Not irInterface Then Return Null
		Return InterfaceSemanticTypeForNamed(TNamedSemanticType(typeSymbol.declaredType), irInterface, 0)
	End Method

	Method InterfaceSemanticTypeForNamed:TNamedSemanticType(namedType:TNamedSemanticType, irInterface:TCompilerIrInterface, depth:Int)
		If Not namedType Or Not namedType.symbol Or Not irInterface Or depth > 64 Then Return Null
		Local info:TTypeInheritanceInfo = analysis.model.InheritanceInfo(namedType.symbol)
		If Not info Then Return Null
		Local substitutions:TMap = TCompilerGenericInheritance.TypeSubstitutions(namedType)
		For Local edge:TInheritanceEdge = EachIn info.interfaceEdges
			Local interfaceType:TSemanticType = TGenericRoutineInference.Substitute(edge.semanticType, substitutions)
			Local candidate:TCompilerIrInterface = InterfaceForType(interfaceType)
			If candidate = irInterface Then Return TNamedSemanticType(interfaceType)
		Next
		For Local edge:TInheritanceEdge = EachIn info.baseEdges
			Local baseType:TNamedSemanticType = TNamedSemanticType(TGenericRoutineInference.Substitute(edge.semanticType, substitutions))
			Local inherited:TNamedSemanticType = InterfaceSemanticTypeForNamed(baseType, irInterface, depth + 1)
			If inherited Then Return inherited
		Next
		Return Null
	End Method

	Method ClassRequirementSlot:TCompilerIrClassFunctionSlot(irClass:TCompilerIrClass, requirement:TSymbol)
		If Not irClass Or Not requirement Then Return Null
		Local dispatchKey:String = TCompilerAbiNamer.ClassMethodSlotName(requirement)
		For Local slot:TCompilerIrClassFunctionSlot = EachIn irClass.functionSlots
			If slot.isMethod And slot.dispatchKey = dispatchKey Then Return slot
		Next
		Return Null
	End Method

	Method FindConcreteInterfaceImplementation:TSymbol(typeSymbol:TSymbol, requirement:TCompilerIrInterfaceMethod)
		If Not typeSymbol Or Not requirement Then Return Null
		If typeSymbol.memberScope Then
			For Local candidate:TSymbol = EachIn typeSymbol.memberScope.LookupLocal(requirement.name)
				If ConcreteInterfaceSignaturesMatch(candidate, requirement) Then Return candidate
			Next
		End If
		Local baseSymbol:TSymbol = ExplicitBaseSymbol(typeSymbol)
		If baseSymbol Then Return FindConcreteInterfaceImplementation(baseSymbol, requirement)
		Return Null
	End Method

	Method BuildUsingCloseCall:TCompilerIrExpression(resourceSymbol:TSymbol, variable:TCompilerIrVariableDeclaration, syntax:TSyntaxNode)
		If Not resourceSymbol Or Not variable Then Return Null
		Local named:TNamedSemanticType = TNamedSemanticType(resourceSymbol.declaredType)
		Local closeInterface:TCompilerIrInterface = InterfaceForType(resourceSymbol.declaredType)
		Local interfaces:TNamedSemanticType[]
		If named And named.symbol And named.symbol.kind = SYMBOL_TYPE Then CollectImplementedInterfaces(named.symbol, interfaces, New TMap)
		For Local candidateType:TNamedSemanticType = EachIn interfaces
			Local candidate:TCompilerIrInterface = InterfaceForType(candidateType)
			If candidate And candidate.name.ToLower() = "icloseable" Then closeInterface = candidate; Exit
		Next
		If Not closeInterface Then
			AddUnsupported("BMXC1214", TBccMessages.IrLoweringUsingResourceDoesNotExposeCloseableContract(resourceSymbol.name), syntax)
			Return Null
		End If
		Local closeMethod:TCompilerIrInterfaceMethod
		For Local candidateMethod:TCompilerIrInterfaceMethod = EachIn closeInterface.methods
			If candidateMethod.name.ToLower() = "close" And candidateMethod.parameters.length = 0 Then closeMethod = candidateMethod; Exit
		Next
		If Not closeMethod Then
			AddUnsupported("BMXC1214", TBccMessages.IrLoweringUsingResourceInterfaceCloseMethodMissing(), syntax)
			Return Null
		End If
		Local reference:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
		reference.kind = IR_EXPRESSION_SYMBOL
		reference.semanticType = variable.semanticType
		reference.source = variable.source
		reference.symbolId = variable.symbolId
		reference.name = variable.name
		Local cast:TCompilerIrInterfaceCast = New TCompilerIrInterfaceCast
		cast.kind = IR_EXPRESSION_INTERFACE_CAST
		cast.semanticType = closeInterface.semanticType
		cast.source = variable.source
		cast.interfaceId = closeInterface.interfaceId
		cast.operand = reference
		Local call:TCompilerIrCall = New TCompilerIrCall
		call.kind = IR_EXPRESSION_CALL
		call.semanticType = closeMethod.returnType
		call.source = variable.source
		call.functionName = closeMethod.name
		call.dispatchKind = IR_CALL_DISPATCH_INTERFACE
		call.receiver = cast
		call.interfaceId = closeInterface.interfaceId
		call.interfaceSlotId = closeMethod.slotId
		Return call
	End Method

	Method BuildIteratorCleanup:TCompilerIrUsingResource(iterator:TCompilerIrExpression, syntax:TSyntaxNode)
		If Not iterator Then Return Null
		Local closeInterface:TCompilerIrInterface = EnsureImportedRuntimeInterface("brl_blitz_ICloseable")
		If Not closeInterface Then Return Null
		Local closeMethod:TCompilerIrInterfaceMethod
		For Local candidate:TCompilerIrInterfaceMethod = EachIn closeInterface.methods
			If candidate.name.ToLower() = "close" And candidate.parameters.length = 0 Then closeMethod = candidate; Exit
		Next
		If Not closeMethod Then Return Null

		Local resource:TCompilerIrUsingResource = New TCompilerIrUsingResource
		resource.variable = New TCompilerIrVariableDeclaration
		resource.variable.kind = IR_STATEMENT_VARIABLE
		resource.variable.source = SourceOf(syntax)
		resource.variable.symbolId = NewTemporaryId()
		resource.variable.name = "closeableIterator"
		resource.variable.storage = "local"
		resource.variable.semanticType = closeInterface.semanticType
		resource.variable.initializer = ManagedDefault(closeInterface.semanticType, IR_MANAGED_REFERENCE_OBJECT, resource.variable.source)
		resource.variable.isVolatile = True

		Local cast:TCompilerIrInterfaceCast = New TCompilerIrInterfaceCast
		cast.kind = IR_EXPRESSION_INTERFACE_CAST
		cast.semanticType = closeInterface.semanticType
		cast.source = resource.variable.source
		cast.interfaceId = closeInterface.interfaceId
		cast.operand = iterator
		resource.initializer = cast

		Local reference:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
		reference.kind = IR_EXPRESSION_SYMBOL
		reference.semanticType = closeInterface.semanticType
		reference.source = resource.variable.source
		reference.symbolId = resource.variable.symbolId
		reference.name = resource.variable.name
		Local call:TCompilerIrCall = New TCompilerIrCall
		call.kind = IR_EXPRESSION_CALL
		call.semanticType = closeMethod.returnType
		call.source = resource.variable.source
		call.functionName = closeMethod.name
		call.dispatchKind = IR_CALL_DISPATCH_INTERFACE
		call.receiver = reference
		call.interfaceId = closeInterface.interfaceId
		call.interfaceSlotId = closeMethod.slotId
		resource.closeCall = call

		resource.truth = New TCompilerIrManagedTruth
		TCompilerIrManagedTruth(resource.truth).kind = IR_EXPRESSION_MANAGED_TRUTH
		TCompilerIrManagedTruth(resource.truth).semanticType = "Int"
		TCompilerIrManagedTruth(resource.truth).source = resource.variable.source
		TCompilerIrManagedTruth(resource.truth).operand = reference
		TCompilerIrManagedTruth(resource.truth).managedKind = IR_MANAGED_REFERENCE_OBJECT
		Return resource
	End Method

	Method ConcreteInterfaceSignaturesMatch:Int(candidate:TSymbol, requirement:TCompilerIrInterfaceMethod)
		If Not candidate Or candidate.kind <> SYMBOL_ROUTINE Or candidate.isAbstract Or Not requirement Then Return False
		If candidate.name.ToLower() <> requirement.name.ToLower() Then Return False
		If Not ConcreteInterfaceTypeMatches(candidate.declaredType, requirement.returnType) Then Return False
		If candidate.parameters.length <> requirement.parameters.length Then Return False
		For Local index:Int = 0 Until candidate.parameters.length
			If Not ConcreteInterfaceTypeMatches(candidate.parameters[index].semanticType, requirement.parameters[index].semanticType) Then Return False
			If candidate.parameters[index].passingMode <> requirement.parameters[index].passingMode Then Return False
		Next
		Return True
	End Method

	Method ConcreteInterfaceTypeMatches:Int(candidate:TSemanticType, requirementType:String)
		If TypeName(candidate).ToLower() = requirementType.ToLower() Then Return True
		' Specialized generic Interface records use canonical rank-bearing Array
		' names (for example int[1]), while source-facing semantic names retain
		' BlitzMax spelling (Int[]). Compare the canonical closed type before
		' falling through to runtime ABI identities.
		If CanonicalSemanticTypeName(candidate) = requirementType.ToLower() Then Return True
		Local separator:Int = requirementType.Find(":")
		If separator < 0 Then Return False
		Local runtimeKind:String = requirementType[..separator].ToLower()
		Local runtimeAbiName:String = requirementType[separator + 1..]
		Select runtimeKind
			Case "@runtime-class"
				Local irClass:TCompilerIrClass = ClassForType(candidate)
				Return irClass And irClass.abiName.ToLower() = runtimeAbiName.ToLower()
			Case "@runtime-interface"
				Local irInterface:TCompilerIrInterface = InterfaceForType(candidate)
				Return irInterface And irInterface.abiName.ToLower() = runtimeAbiName.ToLower()
			Case "@runtime-struct"
				Local irStruct:TCompilerIrStruct = StructForType(candidate)
				If irStruct Then Return irStruct.abiName.ToLower() = runtimeAbiName.ToLower()
				Local importedStruct:TCompilerIrImportedStruct = ImportedStructForType(candidate)
				Return importedStruct And importedStruct.abiName.ToLower() = runtimeAbiName.ToLower()
			Case "@runtime-enum"
				Local irEnum:TCompilerIrEnum = EnumForType(candidate)
				Return irEnum And irEnum.abiName.ToLower() = runtimeAbiName.ToLower()
		End Select
		Return False
	End Method

	Method CollectImplementedInterfaces(typeSymbol:TSymbol, interfaces:TNamedSemanticType[] Var, seen:TMap)
		If Not typeSymbol Then Return
		Local baseSymbol:TSymbol = ExplicitBaseSymbol(typeSymbol)
		If baseSymbol Then CollectImplementedInterfaces(baseSymbol, interfaces, seen)
		Local info:TTypeInheritanceInfo = analysis.model.InheritanceInfo(typeSymbol)
		If Not info Then Return
		For Local edge:TInheritanceEdge = EachIn info.interfaceEdges
			Local namedInterface:TNamedSemanticType = TNamedSemanticType(edge.semanticType)
			CollectInterfaceClosure(namedInterface, interfaces, seen)
		Next
	End Method

	Method CollectInterfaceClosure(namedInterface:TNamedSemanticType, interfaces:TNamedSemanticType[] Var, seen:TMap)
		If Not namedInterface Or Not namedInterface.symbol Or seen.Contains(namedInterface.symbol) Then Return
		Local info:TTypeInheritanceInfo = analysis.model.InheritanceInfo(namedInterface.symbol)
		If info Then
			Local interfaceEdges:TInheritanceEdge[] = info.baseEdges + info.interfaceEdges
			For Local edge:TInheritanceEdge = EachIn interfaceEdges
				CollectInterfaceClosure(TNamedSemanticType(edge.semanticType), interfaces, seen)
			Next
		End If
		If Not seen.Contains(namedInterface.symbol) Then
			seen.Insert(namedInterface.symbol, namedInterface.symbol)
			interfaces :+ [namedInterface]
		End If
	End Method

	Method FindInterfaceImplementation:TSymbol(typeSymbol:TSymbol, requirement:TSymbol, interfaceType:TNamedSemanticType)
		If Not typeSymbol Or Not requirement Then Return Null
		If typeSymbol.memberScope Then
			Local validator:TInheritanceValidator = New TInheritanceValidator
			validator.model = analysis.model
			For Local candidate:TSymbol = EachIn typeSymbol.memberScope.LookupLocal(requirement.name)
				If candidate.kind = SYMBOL_ROUTINE And Not candidate.isAbstract And validator.OverrideSignaturesMatch(candidate, requirement, interfaceType) Then Return candidate
			Next
		End If
		Local baseSymbol:TSymbol = ExplicitBaseSymbol(typeSymbol)
		If baseSymbol Then Return FindInterfaceImplementation(baseSymbol, requirement, interfaceType)
		Return Null
	End Method

	Method CompleteClassRoutines(symbol:TSymbol)
		If completedClassRoutines.Contains(symbol) Then Return
		Local owner:TCompilerIrClass = TCompilerIrClass(classesBySymbol.ValueForKey(symbol))
		If Not owner Then Return
		Local baseType:TSemanticType = ExplicitBaseType(symbol)
		Local namedBase:TNamedSemanticType = TNamedSemanticType(baseType)
		Local baseSymbol:TSymbol
		If namedBase Then baseSymbol = namedBase.symbol
		Local baseClass:TCompilerIrClass
		If baseSymbol Then baseClass = TCompilerIrClass(classesBySymbol.ValueForKey(baseSymbol))
		If baseClass Then
			CompleteClassRoutines(baseSymbol)
			For Local inherited:TCompilerIrClassFunctionSlot = EachIn baseClass.functionSlots
				owner.functionSlots :+ [CloneClassSlot(inherited)]
			Next
			owner.toStringFunctionId = baseClass.toStringFunctionId
			owner.compareFunctionId = baseClass.compareFunctionId
			owner.sendMessageFunctionId = baseClass.sendMessageFunctionId
			owner.hashCodeFunctionId = baseClass.hashCodeFunctionId
			owner.equalsFunctionId = baseClass.equalsFunctionId
		Else If owner.baseImportedClassId.length Then
			Local importedBase:TCompilerIrImportedClass = ImportedClassById(owner.baseImportedClassId)
			If importedBase Then
				For Local inherited:TCompilerIrClassFunctionSlot = EachIn importedBase.functionSlots
					owner.functionSlots :+ [CloneClassSlot(inherited)]
				Next
				owner.toStringFunctionId = importedBase.toStringFunctionId
				owner.compareFunctionId = importedBase.compareFunctionId
				owner.sendMessageFunctionId = importedBase.sendMessageFunctionId
				owner.hashCodeFunctionId = importedBase.hashCodeFunctionId
				owner.equalsFunctionId = importedBase.equalsFunctionId
			End If
		End If
		If symbol.memberScope Then
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If member.kind = SYMBOL_ROUTINE Then BuildRoutineShell(member, owner, baseSymbol, Null, baseType)
			Next
		End If
		If owner.isAbstract Then CompleteAbstractInterfaceSlots(symbol, owner)
		completedClassRoutines.Insert(symbol, symbol)
	End Method

	Method BuildRoutineShell(symbol:TSymbol, owner:TCompilerIrClass, baseSymbol:TSymbol = Null, ownerStruct:TCompilerIrStruct = Null, baseType:TSemanticType = Null)
		If functionsBySymbol.Contains(symbol) Then Return
		If GenericRoutineTemplatePlanned(symbol) Then Return
		If Not IsLowerableRoutine(symbol) Then Return
		Local routine:TCompilerIrFunction = New TCompilerIrFunction
		routine.functionId = "fn" + nextFunctionId
		nextFunctionId :+ 1
		Local functionLiteral:TFunctionLiteralExpressionSyntax = TFunctionLiteralExpressionSyntax(symbol.declaration)
		routine.name = symbol.name
		routine.debugName = routine.name
		routine.noMangle = symbol.metadata And symbol.metadata.Has("nomangle")
		routine.abiName = TCompilerAbiNamer.RoutineName(analysis.model, symbol, routine.functionId)
		Local legacySourceUnit:String = SourceOf(symbol.declaration).path
		If options And options.sourceUnitPath.length Then legacySourceUnit = options.sourceUnitPath
		If options And options.applicationSourceUnit And routine.noMangle Then
			routine.legacyAliasName = TCompilerAbiNamer.LegacyApplicationSourceRoutineName(symbol, legacySourceUnit)
		Else If (analysis.model And analysis.model.moduleName.length) Or routine.noMangle Then
			routine.legacyAliasName = TCompilerAbiNamer.LegacySourceRoutineName(analysis.model, symbol, legacySourceUnit)
		End If
		If functionLiteral Then routine.legacyAliasName = ""
		If genericPlan And genericPlan.specializationRoutineAbis.Contains(symbol) Then routine.abiName = String(genericPlan.specializationRoutineAbis.ValueForKey(symbol))
		routine.returnType = TypeName(symbol.declaredType)
		routine.isIteratorFactory = symbol.isIteratorRoutine
		If symbol.iteratorElementType Then routine.iteratorElementType = TypeName(symbol.iteratorElementType)
		Local callableReturn:TCallableSemanticType = TCallableSemanticType(symbol.declaredType)
		If callableReturn Then
			routine.callableReturnType = TypeName(callableReturn.returnType)
			routine.callableReturnParameters = CallableParameters(callableReturn)
			routine.callableReturnCallingConvention = callableReturn.callingConvention
		End If
		routine.callingConvention = symbol.callingConvention
		routine.visibility = symbol.visibility
		routine.source = SourceForSymbol(symbol)
		If functionLiteral Then
			routine.isFunctionLiteral = True
			routine.debugName = FunctionLiteralDebugName(symbol, functionLiteral, routine.source)
		End If
		If routine.noMangle Then
			routine.abiName = routine.legacyAliasName
		End If
		routine.metadata = MetadataOf(symbol)
		Local declaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(symbol.declaration)
		If callableReturn And declaration And declaration.signature And declaration.signature.callableReturnType Then ApplyCallableParameterNames(routine.callableReturnParameters, declaration.signature.callableReturnType)
		routine.isMethod = declaration And declaration.isMethod
		' Production bcc assigns the next numeric linkage suffix when a source
		' unit declares a top-level routine whose natural ABI name is already
		' owned by an imported source unit.  This is distinct from overload
		' mangling: the declarations may have identical parameters and differ
		' only by a covariant result, as in replaceable application services.
		' Retain that source-unit shadowing ABI so both public headers can be
		' included together without conflicting C prototypes, and do not
		' recreate the occupied unsuffixed alias.
		If Not owner And Not ownerStruct And Not routine.isMethod And Not routine.noMangle And routine.visibility = VISIBILITY_PUBLIC Then
			Local shadowSuffix:Int = ImportedRoutineShadowSuffix(routine.abiName)
			If shadowSuffix Then
				routine.abiName :+ String(shadowSuffix)
				routine.suppressLegacyAlias = True
			End If
		End If
		routine.isAbstract = symbol.isAbstract
		routine.isFinal = RoutineDeclarationIsFinal(declaration)
		If routine.isMethod And symbol.name.ToLower() = "new" Then routine.lifecycleKind = IR_LIFECYCLE_CONSTRUCTOR
		If routine.isMethod And symbol.name.ToLower() = "delete" Then routine.lifecycleKind = IR_LIFECYCLE_DESTRUCTOR
		If ownerStruct And routine.lifecycleKind = IR_LIFECYCLE_DESTRUCTOR Then
			AddUnsupported("BMXC1195", TBccMessages.IrLoweringStructCannotDeclareDeleteMethod(), declaration)
			Return
		End If
		If routine.isMethod Then routine.objectSlotKind = ObjectSlotKind(symbol)
		If owner Then
			routine.ownerClassId = owner.classId
		End If
		If ownerStruct Then routine.ownerStructId = ownerStruct.structId
		If owner And owner.isPublished And routine.isMethod Then
			routine.implementationAbiName = routine.abiName
			If Not routine.implementationAbiName.StartsWith("_") Then routine.implementationAbiName = "_" + routine.implementationAbiName
			' Production compact interfaces publish Type constructors by their
			' actual pointer-receiver implementation identity. Ordinary methods
			' retain their unprefixed linkage identity.
			If routine.lifecycleKind = IR_LIFECYCLE_CONSTRUCTOR Then routine.abiName = routine.implementationAbiName
		End If
		If ownerStruct And ownerStruct.isPublished And routine.isMethod Then routine.implementationAbiName = "_" + routine.abiName
		ApplyInstrumentation(routine, declaration)
		functionsBySymbol.Insert(symbol, routine)
		routineSymbols :+ [symbol]
		result.functions :+ [routine]
		If ownerStruct And routine.lifecycleKind = IR_LIFECYCLE_CONSTRUCTOR Then ownerStruct.constructorFunctionIds :+ [routine.functionId]
		If owner And routine.lifecycleKind = IR_LIFECYCLE_CONSTRUCTOR Then
			If symbol.parameters.length = 0 Then owner.defaultConstructorFunctionId = routine.functionId
		Else If owner And routine.lifecycleKind = IR_LIFECYCLE_DESTRUCTOR Then
			owner.destructorFunctionId = routine.functionId
		Else If owner And routine.objectSlotKind <> IR_OBJECT_SLOT_NONE Then
			SetObjectSlotFunction(owner, routine.objectSlotKind, routine.functionId)
		Else If owner Then
			Local slot:TCompilerIrClassFunctionSlot
			Local overridden:TSymbol
			Local dispatchKey:String = TCompilerAbiNamer.ClassSlotName(symbol)
			If routine.isMethod And baseSymbol Then
				Local validator:TInheritanceValidator = New TInheritanceValidator
				validator.model = analysis.model
				Local overriddenBaseType:TSemanticType = baseType
				If Not overriddenBaseType Then overriddenBaseType = baseSymbol.declaredType
				overridden = validator.OverriddenRoutine(symbol, overriddenBaseType, 0)
				If overridden Then slot = TCompilerIrClassFunctionSlot(slotsByRoutineSymbol.ValueForKey(overridden))
				If overridden And Not slot And owner.baseImportedClassId.length Then
					Local importedBase:TCompilerIrImportedClass = ImportedClassById(owner.baseImportedClassId)
					Local importedOverride:TCompilerIrImportedMethod = GenericImportedMethod(importedBase, symbol)
					If importedOverride Then
						For Local importedSlot:TCompilerIrClassFunctionSlot = EachIn importedBase.functionSlots
							If importedSlot.slotName = importedOverride.slotName Then slot = importedSlot; Exit
						Next
					End If
				End If
				If Not slot Then
					For Local inheritedIndex:Int = 0 Until owner.functionSlots.length
						Local inheritedSlot:TCompilerIrClassFunctionSlot = owner.functionSlots[inheritedIndex]
						If inheritedSlot.isMethod And inheritedSlot.isAbstract And inheritedSlot.dispatchKey = dispatchKey Then
							slot = inheritedSlot
							Exit
						End If
					Next
				End If
			Else If Not routine.isMethod Then
				' Type functions are statically selected rather than virtual,
				' but their class-table entry still occupies ABI layout. A
				' same-signature declaration hides the inherited entry in
				' place, even when its return type is more specific.
				For Local inheritedIndex:Int = 0 Until owner.functionSlots.length
					Local inheritedSlot:TCompilerIrClassFunctionSlot = owner.functionSlots[inheritedIndex]
					If Not inheritedSlot.isMethod And inheritedSlot.dispatchKey = dispatchKey Then
						slot = CloneClassSlot(inheritedSlot)
						owner.functionSlots[inheritedIndex] = slot
						Exit
					End If
				Next
			End If
			If slot Then
				If routine.isMethod Then
					slot = CloneClassSlot(slot)
					For Local index:Int = 0 Until owner.functionSlots.length
						If owner.functionSlots[index].slotId = slot.slotId Then owner.functionSlots[index] = slot; Exit
					Next
				End If
			Else
				slot = New TCompilerIrClassFunctionSlot
				slot.slotId = "cf" + owner.functionSlots.length
				slot.dispatchKey = dispatchKey
				slot.declaringClassId = owner.classId
				If owner.isPublished Then slot.slotName = TCompilerAbiNamer.ClassSlotName(symbol)
				owner.functionSlots :+ [slot]
			End If
			If Not slot.dispatchKey.length Then slot.dispatchKey = dispatchKey
			routine.classSlotId = slot.slotId
			slot.functionId = routine.functionId
			slot.name = routine.name
			slot.abiName = routine.abiName
			slot.returnType = routine.returnType
			slot.callableReturnType = routine.callableReturnType
			slot.callableReturnParameters = routine.callableReturnParameters
			slot.callableReturnCallingConvention = routine.callableReturnCallingConvention
			slot.callingConvention = routine.callingConvention
			slot.source = routine.source
			slot.metadata = routine.metadata
			slot.isMethod = routine.isMethod
			slot.isAbstract = routine.isAbstract
			If routine.isMethod Then slot.receiverClassId = owner.classId
			If routine.isMethod Then slot.receiverImportedClassId = ""
			slotsByRoutineSymbol.Insert(symbol, slot)
		End If
		BuildNestedRoutineShells(symbol.memberScope)
	End Method

	Method FunctionLiteralDebugName:String(symbol:TSymbol, literal:TFunctionLiteralExpressionSyntax, source:TCompilerSourceLocation)
		Local kind:String = "Function"
		If literal And TClosureSemanticType(analysis.model.ExpressionType(literal)) Then kind = "Closure"
		Local owner:TSymbol = ContainingRoutineSymbol(symbol)
		While owner And TFunctionLiteralExpressionSyntax(owner.declaration)
			owner = ContainingRoutineSymbol(owner)
		Wend
		Local ownerName:String = "module initialization"
		If owner Then ownerName = owner.name
		Local result:String = kind + " in " + ownerName
		If source And source.line > 0 Then result :+ " at line " + source.line
		Return result
	End Method

	Method ImportedRoutineShadowSuffix:Int(baseAbiName:String)
		If Not analysis Or Not analysis.model Or Not baseAbiName.length Then Return 0
		If Not ImportedRoutineAbiInUse(baseAbiName) Then Return 0
		Local suffix:Int = 2
		While ImportedRoutineAbiInUse(baseAbiName + suffix)
			suffix :+ 1
		Wend
		Return suffix
	End Method

	Method ImportedRoutineAbiInUse:Int(abiName:String)
		For Local importedScope:TScope = EachIn analysis.model.importedScopes
			For Local importedSymbol:TSymbol = EachIn importedScope.declaredSymbols
				If importedSymbol.kind <> SYMBOL_ROUTINE Or Not importedSymbol.externalName.length Then Continue
				If importedSymbol.externalName.ToLower() = abiName.ToLower() Then Return True
			Next
		Next
		Return False
	End Method

	Method CompleteAbstractInterfaceSlots(symbol:TSymbol, owner:TCompilerIrClass)
		If Not symbol Or Not owner Then Return
		Local implementedInterfaces:TCompilerIrInterface[] = New TCompilerIrInterface[0]
		CollectImplementedInterfaceRecords(symbol, implementedInterfaces, New TMap)
		For Local irInterface:TCompilerIrInterface = EachIn implementedInterfaces
			For Local interfaceMethod:TCompilerIrInterfaceMethod = EachIn irInterface.methods
				Local requirement:TSymbol = TSymbol(interfaceMethodSymbols.ValueForKey(interfaceMethod))
				If Not requirement Then Continue
				If requirement.interfaceMethodKind = INTERFACE_METHOD_DEFAULT Then Continue
				Local namedInterface:TNamedSemanticType = InterfaceSemanticTypeForSymbol(symbol, irInterface)
				If namedInterface And FindInterfaceImplementation(symbol, requirement, namedInterface) Then Continue
				Local dispatchKey:String = TCompilerAbiNamer.ClassMethodSlotName(requirement)
				Local existingSlot:TCompilerIrClassFunctionSlot
				For Local candidate:TCompilerIrClassFunctionSlot = EachIn owner.functionSlots
					If candidate.isMethod And candidate.dispatchKey = dispatchKey Then existingSlot = candidate; Exit
				Next
				If existingSlot Then Continue

				Local abstractRoutine:TCompilerIrFunction = EnsureAbstractInterfaceFunction(requirement, irInterface, interfaceMethod)
				If Not abstractRoutine Then Continue
				Local slot:TCompilerIrClassFunctionSlot = New TCompilerIrClassFunctionSlot
				slot.slotId = "cf" + owner.functionSlots.length
				slot.dispatchKey = dispatchKey
				slot.declaringClassId = owner.classId
				slot.receiverClassId = owner.classId
				slot.functionId = abstractRoutine.functionId
				slot.name = interfaceMethod.name
				slot.abiName = abstractRoutine.abiName
				If owner.isPublished Then slot.slotName = dispatchKey
				slot.returnType = interfaceMethod.returnType
				slot.callableReturnType = interfaceMethod.callableReturnType
				slot.callableReturnParameters = interfaceMethod.callableReturnParameters
				slot.callableReturnCallingConvention = interfaceMethod.callableReturnCallingConvention
				slot.callingConvention = interfaceMethod.callingConvention
				slot.parameters = interfaceMethod.parameters
				slot.isMethod = True
				slot.isAbstract = True
				slot.source = interfaceMethod.source
				owner.functionSlots :+ [slot]
			Next
		Next
	End Method

	Method EnsureAbstractInterfaceFunction:TCompilerIrFunction(requirement:TSymbol, irInterface:TCompilerIrInterface, interfaceMethod:TCompilerIrInterfaceMethod)
		Local existing:TCompilerIrFunction = TCompilerIrFunction(abstractInterfaceFunctionsByMethod.ValueForKey(requirement))
		If existing Then Return existing
		Local routine:TCompilerIrFunction = New TCompilerIrFunction
		routine.functionId = "fn" + nextFunctionId
		nextFunctionId :+ 1
		routine.name = interfaceMethod.name
		routine.abiName = interfaceMethod.abiName
		If routine.abiName.length Then routine.implementationAbiName = "_" + routine.abiName
		routine.returnType = interfaceMethod.returnType
		routine.callableReturnType = interfaceMethod.callableReturnType
		routine.callableReturnParameters = interfaceMethod.callableReturnParameters
		routine.callableReturnCallingConvention = interfaceMethod.callableReturnCallingConvention
		routine.callingConvention = interfaceMethod.callingConvention
		routine.parameters = interfaceMethod.parameters
		routine.isMethod = True
		routine.isAbstract = True
		routine.ownerInterfaceId = irInterface.interfaceId
		routine.source = interfaceMethod.source
		Local receiver:TCompilerIrParameter = New TCompilerIrParameter
		receiver.symbolId = "abstract_receiver_" + routine.functionId
		receiver.name = "self"
		receiver.semanticType = irInterface.semanticType
		routine.receiver = receiver
		result.functions :+ [routine]
		abstractInterfaceFunctionsByMethod.Insert(requirement, routine)
		Return routine
	End Method

	Method BuildNestedRoutineShells(scope:TScope)
		If Not scope Then Return
		For Local nested:TSymbol = EachIn scope.declaredSymbols
			If nested.kind = SYMBOL_ROUTINE Then BuildRoutineShell(nested, Null)
		Next
		For Local child:TScope = EachIn scope.children
			' A nested routine owns its own subtree and BuildRoutineShell has
			' already traversed it. Descend through lexical control-flow scopes,
			' where BlitzMax also permits local Function declarations.
			If child And child.kind <> SCOPE_ROUTINE Then BuildNestedRoutineShells(child)
		Next
	End Method

	Function SetObjectSlotFunction(irClass:TCompilerIrClass, slotKind:Int, functionId:String)
		Select slotKind
			Case IR_OBJECT_SLOT_TO_STRING
				irClass.toStringFunctionId = functionId
			Case IR_OBJECT_SLOT_COMPARE
				irClass.compareFunctionId = functionId
			Case IR_OBJECT_SLOT_SEND_MESSAGE
				irClass.sendMessageFunctionId = functionId
			Case IR_OBJECT_SLOT_HASH_CODE
				irClass.hashCodeFunctionId = functionId
			Case IR_OBJECT_SLOT_EQUALS
				irClass.equalsFunctionId = functionId
		End Select
	End Function

	Method StructById:TCompilerIrStruct(structId:String)
		For Local irStruct:TCompilerIrStruct = EachIn result.structs
			If irStruct.structId = structId Then Return irStruct
		Next
		Return Null
	End Method

	Method ImportedStructByIrId:TCompilerIrImportedStruct(importedStructId:String)
		For Local importedStruct:TCompilerIrImportedStruct = EachIn result.importedStructs
			If importedStruct.importedStructId = importedStructId Then Return importedStruct
		Next
		Return Null
	End Method

	Method FunctionById:TCompilerIrFunction(functionId:String)
		For Local routine:TCompilerIrFunction = EachIn result.functions
			If routine.functionId = functionId Then Return routine
		Next
		Return Null
	End Method

	Method IsLowerableRoutine:Int(symbol:TSymbol)
		If Not symbol Or symbol.kind <> SYMBOL_ROUTINE Or symbol.isImported Then Return False
		' A non-generic method or literal can still be open because its containing
		' Type is generic. Its canonical specialization unit is the sole code owner;
		' ordinary IR must not attempt to lower unresolved Type parameters.
		If HasOpenGenericOwner(symbol.containingScope) Then Return False
		Local declaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(symbol.declaration)
		Local functionLiteral:TFunctionLiteralExpressionSyntax = TFunctionLiteralExpressionSyntax(symbol.declaration)
		If Not declaration And Not functionLiteral Then Return False
		If symbol.isExternal Then Return False
		If symbol.genericArity Then
			AddUnsupported("BMXC1105", TBccMessages.IrLoweringGenericRoutineRequiresCanonicalSpecialization(), declaration)
			Return False
		End If
		If Not IsSupportedReturnType(symbol.declaredType) Then
			AddUnsupported("BMXC1106", TBccMessages.IrLoweringRoutineReturnTypeOutsideScalarSlice(TypeName(symbol.declaredType)), declaration)
			Return False
		End If
		For Local parameter:TSemanticParameter = EachIn symbol.parameters
			Local callableType:TCallableSemanticType
			If parameter Then callableType = TCallableSemanticType(parameter.semanticType)
			If callableType And parameter.passingMode <> PARAMETER_PASS_VALUE Then
				AddUnsupported("BMXC1107", TBccMessages.IrLoweringCallableParametersRequireValuePassing(), declaration)
				Return False
			End If
			If callableType And declaration And declaration.isMethod And symbol.name.ToLower() = "delete" Then
				AddUnsupported("BMXC1107", TBccMessages.IrLoweringCallableDestructorParametersOutsideLifecycleAbi(), declaration)
				Return False
			End If
			If parameter And Not IsSupportedAbiParameterType(parameter.semanticType) Then
				AddUnsupported("BMXC1107", TBccMessages.IrLoweringParameterTypeOutsideOrdinaryCAbiSlice(TypeName(parameter.semanticType)), declaration)
				Return False
			End If
			If Not IsSupportedParameterMode(parameter) Then
				AddUnsupported("BMXC1107", TBccMessages.IrLoweringVarParameterRequiresAddressableAbiType(), declaration)
				Return False
			End If
		Next
		Return True
	End Method

	Method NewTemporaryId:String()
		Local result:String = "t" + nextTemporaryId
		nextTemporaryId :+ 1
		Return result
	End Method

	Function IsInstanceMethodSymbol:Int(routine:TSymbol)
		If Not routine Then Return False
		If routine.interfaceRecord Then Return routine.interfaceRecord.kind = INTERFACE_RECORD_METHOD
		Local declaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(routine.declaration)
		Return declaration And declaration.isMethod
	End Function

	Method ManagedDefault:TCompilerIrManagedDefault(semanticType:String, managedKind:Int, source:TCompilerSourceLocation)
		Local value:TCompilerIrManagedDefault = New TCompilerIrManagedDefault
		value.kind = IR_EXPRESSION_MANAGED_DEFAULT
		value.semanticType = semanticType
		value.source = source
		value.managedKind = managedKind
		Return value
	End Method

	Method MarkCoveragePoint(statement:TCompilerIrStatement, syntax:TSyntaxNode)
		If Not statement Or Not currentRoutine Or Not currentRoutine.coverageInstrumentation Then Return
		Local source:TCompilerSourceLocation = SourceOf(syntax)
		If Not source Or Not source.path.length Or source.line <= 0 Then Return
		statement.coveragePoint = True
	End Method

	Method BuildCoverageCatalog()
		If Not options Or Not options.coverageInstrumentation Or Not result Then Return
		For Local routine:TCompilerIrFunction = EachIn result.functions
			If Not routine Then Continue
			If routine.coverageFunction And routine.source And routine.source.path.length And routine.source.line > 0 Then
				Local file:TCompilerIrCoverageFile = CoverageFile(routine.source.path)
				AddCoverageFunction(file, routine.coverageName, routine.source.line)
			End If
			CollectCoverageBlock(routine.body)
		Next
	End Method

	Method CollectCoverageBlock(block:TCompilerIrBlock)
		If Not block Then Return
		For Local statement:TCompilerIrStatement = EachIn block.statements
			If Not statement Then Continue
			If statement.coveragePoint And statement.source And statement.source.path.length And statement.source.line > 0 Then
				AddCoverageLine(CoverageFile(statement.source.path), statement.source.line)
			End If
			Local conditional:TCompilerIrIf = TCompilerIrIf(statement)
			If conditional Then
				CollectCoverageBlock(conditional.thenBody)
				For Local clause:TCompilerIrConditionalClause = EachIn conditional.elseIfClauses
					If clause Then CollectCoverageBlock(clause.body)
				Next
				CollectCoverageBlock(conditional.elseBody)
				Continue
			End If
			Local selected:TCompilerIrSelect = TCompilerIrSelect(statement)
			If selected Then
				For Local selectedCase:TCompilerIrSelectCase = EachIn selected.cases
					If selectedCase Then CollectCoverageBlock(selectedCase.body)
				Next
				CollectCoverageBlock(selected.defaultBody)
				Continue
			End If
			Local guarded:TCompilerIrTry = TCompilerIrTry(statement)
			If guarded Then
				CollectCoverageBlock(guarded.body)
				For Local guardedCatch:TCompilerIrCatch = EachIn guarded.catches
					If guardedCatch Then CollectCoverageBlock(guardedCatch.body)
				Next
				CollectCoverageBlock(guarded.finallyBody)
				Continue
			End If
			Local usingStatement:TCompilerIrUsing = TCompilerIrUsing(statement)
			If usingStatement Then CollectCoverageBlock(usingStatement.body); Continue
			Local whileStatement:TCompilerIrWhile = TCompilerIrWhile(statement)
			If whileStatement Then CollectCoverageBlock(whileStatement.body); Continue
			Local repeatStatement:TCompilerIrRepeat = TCompilerIrRepeat(statement)
			If repeatStatement Then CollectCoverageBlock(repeatStatement.body); Continue
			Local rangeStatement:TCompilerIrForRange = TCompilerIrForRange(statement)
			If rangeStatement Then CollectCoverageBlock(rangeStatement.body); Continue
			Local arrayEach:TCompilerIrForEachArray = TCompilerIrForEachArray(statement)
			If arrayEach Then CollectCoverageBlock(arrayEach.body); Continue
			Local stringEach:TCompilerIrForEachString = TCompilerIrForEachString(statement)
			If stringEach Then CollectCoverageBlock(stringEach.body); Continue
			Local staticEach:TCompilerIrForEachStaticArray = TCompilerIrForEachStaticArray(statement)
			If staticEach Then CollectCoverageBlock(staticEach.body); Continue
			Local objectEach:TCompilerIrForEachObject = TCompilerIrForEachObject(statement)
			If objectEach Then CollectCoverageBlock(objectEach.body)
		Next
	End Method

	Method CoverageFile:TCompilerIrCoverageFile(path:String)
		Local normalized:String = path.Replace("\", "/")
		For Local file:TCompilerIrCoverageFile = EachIn result.coverageFiles
			If file.path = normalized Then Return file
		Next
		Local file:TCompilerIrCoverageFile = New TCompilerIrCoverageFile
		file.path = normalized
		result.coverageFiles :+ [file]
		Return file
	End Method

	Function AddCoverageLine(file:TCompilerIrCoverageFile, line:Int)
		If Not file Or line <= 0 Then Return
		For Local known:Int = EachIn file.lines
			If known = line Then Return
		Next
		file.lines :+ [line]
	End Function

	Function AddCoverageFunction(file:TCompilerIrCoverageFile, name:String, line:Int)
		If Not file Or Not name.length Or line <= 0 Then Return
		For Local known:TCompilerIrCoverageFunction = EachIn file.functions
			If known.name = name And known.line = line Then Return
		Next
		Local value:TCompilerIrCoverageFunction = New TCompilerIrCoverageFunction
		value.name = name
		value.line = line
		file.functions :+ [value]
	End Function

	Method AddUnsupported(code:String, message:String, syntax:TSyntaxNode)
		Local source:TCompilerSourceLocation = SourceOf(syntax)
		diagnostics :+ [TCompilerDiagnostic.Create(code, message, source.path, source.span, source.line, source.column)]
	End Method

	Method ApplyInstrumentation(routine:TCompilerIrFunction, declaration:TRoutineDeclarationSyntax)
		If Not options Then Return
		routine.debugInstrumentation = options.debugInstrumentation
		routine.coverageInstrumentation = options.coverageInstrumentation
		If routine.coverageInstrumentation And Not routine.isAbstract Then
			routine.coverageFunction = True
			If routine.isFunctionLiteral Then
				routine.coverageName = routine.debugName
				' A physical source line may contain more than one literal. Keep
				' the readable debugger identity while making the LCOV function
				' key deterministic and collision-free at source granularity.
				If routine.source And routine.source.column > 0 Then routine.coverageName :+ " column " + routine.source.column
			Else If declaration Then
				routine.coverageName = routine.name
			Else
				routine.coverageName = "__LocalMain"
			End If
		End If
		routine.suppressDebugInfo = compilationNoDebug Or RoutineIsNoDebug(declaration)
	End Method

	Method CompilationHasNoDebug:Int()
		If Not analysis Or Not analysis.syntaxTree Or Not analysis.syntaxTree.root Then Return False
		For Local member:TSyntaxNode = EachIn analysis.syntaxTree.root.members
			Local raw:TRawStatementSyntax = TRawStatementSyntax(member)
			If raw And raw.tokens.length And raw.tokens[0].text.ToLower() = "nodebug" Then Return True
		Next
		Return False
	End Method

	Function RoutineIsNoDebug:Int(declaration:TRoutineDeclarationSyntax)
		If Not declaration Or Not declaration.signature Then Return False
		For Local token:TSyntaxToken = EachIn declaration.signature.modifierTokens
			If token.text.ToLower() = "nodebug" Then Return True
		Next
		Return False
	End Function

	Function RoutineDeclarationIsFinal:Int(declaration:TRoutineDeclarationSyntax)
		If Not declaration Or Not declaration.signature Then Return False
		For Local token:TSyntaxToken = EachIn declaration.signature.modifierTokens
			If token.text.ToLower() = "final" Then Return True
		Next
		Return False
	End Function

	Function TypeDeclarationIsFinal:Int(declaration:TTypeDeclarationSyntax)
		If Not declaration Or Not declaration.header Then Return False
		For Local token:TSyntaxToken = EachIn declaration.header.modifierTokens
			If token.text.ToLower() = "final" Then Return True
		Next
		Return False
	End Function

	Function IsNullType:Int(semanticType:TSemanticType)
		Return TBuiltinSemanticType(semanticType) And semanticType.DisplayName().ToLower() = "null"
	End Function

	Function ImportedStructHasDefaultHelper:Int(importedStruct:TCompilerIrImportedStruct)
		If Not importedStruct Then Return False
		For Local routine:TCompilerIrImportedStructRoutine = EachIn importedStruct.routines
			If routine.isConstructor And Not routine.parameters.length And routine.objectNewAbiName.length Then Return True
		Next
		Return False
	End Function

	Method IsSupportedClassFieldType:Int(semanticType:TSemanticType)
		If IsSupportedValueType(semanticType) Then Return True
		Return IsSupportedCallableType(TCallableSemanticType(semanticType))
	End Method
End Type
