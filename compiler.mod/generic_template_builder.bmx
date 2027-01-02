' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"

Type TCompilerGenericTemplateLoopContext
	Field parent:TCompilerGenericTemplateLoopContext
	Field identity:String
	Field sourceLabel:String
	Field cleanupDepth:Int
	Field continueCleanupDepth:Int
End Type

Type TCompilerGenericTemplateBodyContext
	Field nextLoopId:Int
	Field nextSelectId:Int
	Field activeYieldExceptionFrameDepth:Int
	Field currentLoop:TCompilerGenericTemplateLoopContext
	Field localRoutineContext:TCompilerGenericLocalRoutineContext
	Field activeCleanupSteps:TGenericTemplateNode[] = New TGenericTemplateNode[0]

	Method BeginLoop:TCompilerGenericTemplateLoopContext(sourceLabel:String)
		Local result:TCompilerGenericTemplateLoopContext = New TCompilerGenericTemplateLoopContext
		result.parent = currentLoop
		result.identity = "loop" + nextLoopId
		result.sourceLabel = sourceLabel.ToLower()
		result.cleanupDepth = activeCleanupSteps.length
		result.continueCleanupDepth = result.cleanupDepth
		nextLoopId :+ 1
		currentLoop = result
		Return result
	End Method

	Method EndLoop(loop:TCompilerGenericTemplateLoopContext)
		If loop Then currentLoop = loop.parent
	End Method

	Method NewSelectIdentity:String()
		Local result:String = "select" + nextSelectId
		nextSelectId :+ 1
		Return result
	End Method

	Method PushCleanup(cleanupStep:TGenericTemplateNode)
		activeCleanupSteps :+ [cleanupStep]
	End Method

	Method PopCleanup()
		If activeCleanupSteps.length Then activeCleanupSteps = activeCleanupSteps[..activeCleanupSteps.length - 1]
	End Method

	Method CleanupEdges:TGenericTemplateNode(cleanupDepth:Int = 0)
		If cleanupDepth < 0 Then cleanupDepth = 0
		If cleanupDepth > activeCleanupSteps.length Then cleanupDepth = activeCleanupSteps.length
		If cleanupDepth = activeCleanupSteps.length Then Return Null
		Local result:TGenericTemplateNode = New TGenericTemplateNode
		result.kind = TEMPLATE_NODE_BLOCK
		result.valueText = "cleanup-edges"
		For Local index:Int = activeCleanupSteps.length - 1 To cleanupDepth Step -1
			result.children :+ [activeCleanupSteps[index]]
		Next
		Return result
	End Method

	Method ResolveLoop:TCompilerGenericTemplateLoopContext(labelExpression:TExpressionSyntax)
		If Not labelExpression Then Return currentLoop
		Local name:TNameExpressionSyntax = TNameExpressionSyntax(labelExpression)
		If Not name Or Not name.nameToken Then Return Null
		Local normalized:String = name.nameToken.text.ToLower()
		Local candidate:TCompilerGenericTemplateLoopContext = currentLoop
		While candidate
			If candidate.sourceLabel = normalized Then Return candidate
			candidate = candidate.parent
		Wend
		Return Null
	End Method
End Type

Type TCompilerGenericLocalRoutineContext
	Field visiting:TMap = New TMap
	Field completed:TMap = New TMap
End Type

Type TCompilerOrdinaryClassSlotLayoutEntry
	Field ordinal:Int
	Field implementation:TSymbol
End Type

Type TCompilerGenericTemplateSourceLocator
	Field model:TSemanticModel
	Field documents:TSourceDocumentModel[] = New TSourceDocumentModel[0]
	Field navigators:TSyntaxNavigator[] = New TSyntaxNavigator[0]

	Function Create:TCompilerGenericTemplateSourceLocator(model:TSemanticModel)
		Local result:TCompilerGenericTemplateSourceLocator = New TCompilerGenericTemplateSourceLocator
		result.model = model
		If model And model.snapshot Then result.documents = model.snapshot.documents
		result.navigators = New TSyntaxNavigator[result.documents.length]
		Return result
	End Function

	Method DocumentForSyntax:TSourceDocumentModel(syntax:TSyntaxNode)
		If Not syntax Then Return Null
		For Local index:Int = 0 Until documents.length
			Local document:TSourceDocumentModel = documents[index]
			If Not document Or Not document.tree Then Continue
			Local navigator:TSyntaxNavigator = navigators[index]
			If Not navigator Then
				navigator = TSyntaxNavigator.Create(document.tree)
				navigators[index] = navigator
			End If
			If navigator And navigator.ContainsNode(syntax) Then Return document
		Next
		Return Null
	End Method
End Type

Type TCompilerGenericTemplateBuilder
	' Template publication asks for hundreds of source locations from the same
	' immutable syntax trees. Keep the navigators scoped to one artifact build
	' so those trees are indexed once without retaining compiler state afterward.
	Global activeSourceLocator:TCompilerGenericTemplateSourceLocator

	Function RuntimeInterfaceSlots:TGenericTemplateMember[](value:TSemanticType, model:TSemanticModel, diagnostics:TCompilerDiagnostic[] Var)
		Local result:TGenericTemplateMember[] = New TGenericTemplateMember[0]
		Local named:TNamedSemanticType = TNamedSemanticType(value)
		If Not named Or Not named.symbol Or named.symbol.kind <> SYMBOL_INTERFACE Or named.typeArguments.length Or named.symbol.genericArity Then Return result
		Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(named.symbol.declaration)
		If declaration And declaration.header And declaration.header.genericParameters.length Then Return result
		AppendRuntimeInterfaceSlots(named.symbol, model, result, New TMap, New TMap, diagnostics)
		Return result
	End Function

	Function PopulateRuntimeInterfaceReference(reference:TGenericTemplateInheritanceReference, value:TSemanticType, model:TSemanticModel, diagnostics:TCompilerDiagnostic[] Var, visiting:TMap = Null)
		If Not reference Or Not reference.semanticType Or reference.semanticType.runtimeKind <> TEMPLATE_RUNTIME_INTERFACE Then Return
		Local named:TNamedSemanticType = TNamedSemanticType(value)
		If Not named Or Not named.symbol Or named.symbol.kind <> SYMBOL_INTERFACE Or named.typeArguments.length Or named.symbol.genericArity Then Return
		Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(named.symbol.declaration)
		If declaration And declaration.header And declaration.header.genericParameters.length Then Return
		If Not visiting Then visiting = New TMap
		If visiting.Contains(named.symbol) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericOrdinaryInterfaceInheritanceRecursiveSlotLayout())]
			Return
		End If
		visiting.Insert(named.symbol, named.symbol)
		reference.runtimeInterfaceLayoutPublished = True
		reference.runtimeInterfaceSlots = RuntimeInterfaceSlots(value, model, diagnostics)
		Local info:TTypeInheritanceInfo = model.InheritanceInfo(named.symbol)
		If info Then
			For Local edge:TInheritanceEdge = EachIn info.baseEdges + info.interfaceEdges
				Local parentType:TNamedSemanticType = TNamedSemanticType(edge.semanticType)
				If Not parentType Or Not parentType.symbol Or parentType.symbol.kind <> SYMBOL_INTERFACE Then Continue
				Local parent:TGenericTemplateInheritanceReference = New TGenericTemplateInheritanceReference
				parent.semanticType = TemplateType(edge.semanticType, model, New TSymbol[0], diagnostics)
				parent.source = SourceLocation(edge.syntax, model)
				PopulateRuntimeInterfaceReference(parent, edge.semanticType, model, diagnostics, visiting)
				reference.runtimeInterfaceParents :+ [parent]
			Next
		End If
		visiting.Remove(named.symbol)
	End Function

	Function AppendRuntimeInterfaceSlots(symbol:TSymbol, model:TSemanticModel, slots:TGenericTemplateMember[] Var, seen:TMap, visiting:TMap, diagnostics:TCompilerDiagnostic[] Var)
		If Not symbol Or visiting.Contains(symbol) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericOrdinaryInterfaceInheritanceRecursiveUnresolvedSlotLayout())]
			Return
		End If
		visiting.Insert(symbol, symbol)
		Local info:TTypeInheritanceInfo = model.InheritanceInfo(symbol)
		If info Then
			For Local edge:TInheritanceEdge = EachIn info.baseEdges + info.interfaceEdges
				Local parent:TNamedSemanticType = TNamedSemanticType(edge.semanticType)
				If parent And parent.symbol And parent.symbol.kind = SYMBOL_INTERFACE Then AppendRuntimeInterfaceSlots(parent.symbol, model, slots, seen, visiting, diagnostics)
			Next
		End If
		If symbol.memberScope Then
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If Not member Or member.kind <> SYMBOL_ROUTINE Or member.genericArity Or seen.Contains(member) Then Continue
				seen.Insert(member, member)
				Local slot:TGenericTemplateMember = New TGenericTemplateMember
				slot.kind = TEMPLATE_MEMBER_METHOD
				slot.identity = "runtime-slot:" + slots.length
				slot.name = member.name
				slot.semanticType = TemplateType(member.declaredType, model, New TSymbol[0], diagnostics)
				slot.interfaceMethodKind = member.interfaceMethodKind
				slot.linkageName = member.externalName
				slot.source = SourceLocation(member.declaration, model)
				For Local index:Int = 0 Until member.parameters.length
					Local sourceParameter:TSemanticParameter = member.parameters[index]
					Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
					parameter.name = "arg" + index
					If sourceParameter.symbol Then parameter.name = sourceParameter.symbol.name
					parameter.ordinal = index
					parameter.semanticType = TemplateType(sourceParameter.semanticType, model, New TSymbol[0], diagnostics)
					parameter.passingMode = sourceParameter.passingMode
					parameter.source = slot.source
					slot.parameters :+ [parameter]
				Next
				slots :+ [slot]
			Next
		End If
		visiting.Remove(symbol)
	End Function

	Function Build:TGenericTemplateArtifact(model:TSemanticModel, symbol:TSymbol, definingModuleIdentity:String, languageLinkageRevision:String, diagnostics:String[] Var, deferContentRevision:Int = False)
		Local structured:TCompilerDiagnostic[]
		Local result:TGenericTemplateArtifact = Build(model, symbol, definingModuleIdentity, languageLinkageRevision, structured, deferContentRevision)
		For Local diagnostic:TCompilerDiagnostic = EachIn structured
			diagnostics :+ [diagnostic.code + " " + diagnostic.message]
		Next
		Return result
	End Function

	Function Build:TGenericTemplateArtifact(model:TSemanticModel, symbol:TSymbol, definingModuleIdentity:String, languageLinkageRevision:String, diagnostics:TCompilerDiagnostic[] Var, deferContentRevision:Int = False)
		Local previousSourceLocator:TCompilerGenericTemplateSourceLocator = activeSourceLocator
		activeSourceLocator = TCompilerGenericTemplateSourceLocator.Create(model)
		Local artifact:TGenericTemplateArtifact
		Try
			artifact = BuildArtifact(model, symbol, definingModuleIdentity, languageLinkageRevision, diagnostics, deferContentRevision)
		Catch exception:Object
			activeSourceLocator = previousSourceLocator
			Throw exception
		End Try
		activeSourceLocator = previousSourceLocator
		Return artifact
	End Function

	Function BuildArtifact:TGenericTemplateArtifact(model:TSemanticModel, symbol:TSymbol, definingModuleIdentity:String, languageLinkageRevision:String, diagnostics:TCompilerDiagnostic[] Var, deferContentRevision:Int = False)
		If symbol And symbol.kind = SYMBOL_ROUTINE Then Return BuildRoutine(model, symbol, definingModuleIdentity, languageLinkageRevision, diagnostics, deferContentRevision)
		Local initialDiagnosticCount:Int = diagnostics.length
		If Not model Or Not symbol Or (symbol.kind <> SYMBOL_TYPE And symbol.kind <> SYMBOL_INTERFACE And symbol.kind <> SYMBOL_STRUCT) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3030", TBccMessages.GenericSourceGenericTypeInterfaceStructSymbolRequiredBuildTemplate())]
			Return Null
		End If
		Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(symbol.declaration)
		Local header:TTypeDeclarationHeaderSyntax
		If declaration Then header = declaration.header
		If Not header And symbol.interfaceRecord Then header = symbol.interfaceRecord.typeHeaderSyntax
		If Not header Or Not header.genericParameters.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3030", TBccMessages.GenericTypeNotSourceGenericDeclaration(symbol.name))]
			Return Null
		End If
		If Not definingModuleIdentity.length Then definingModuleIdentity = model.moduleName
		If Not definingModuleIdentity.length And model.syntaxTree And model.syntaxTree.source Then definingModuleIdentity = "source:" + model.syntaxTree.source.path

		Local artifact:TGenericTemplateArtifact = New TGenericTemplateArtifact
		artifact.identity = New TGenericTemplateIdentity
		artifact.identity.moduleName = definingModuleIdentity
		If symbol.visibility <> VISIBILITY_PUBLIC Then artifact.identity.moduleName = PrivateTypeTemplateModule(model)
		artifact.identity.qualifiedName = symbol.QualifiedName()
		artifact.identity.arity = header.genericParameters.length
		artifact.identity.declarationKind = GENERIC_DECLARATION_TYPE
		artifact.languageLinkageRevision = languageLinkageRevision
		artifact.source = SourceLocation(symbol.declaration, model)
		artifact.visibility = symbol.visibility
		artifact.isAbstract = symbol.isAbstract
		artifact.metadata = TemplateMetadata(symbol, model)
		Select symbol.kind
			Case SYMBOL_INTERFACE artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE
			Case SYMBOL_STRUCT artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT
			Default artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_CLASS
		End Select

		Local parameterSymbols:TSymbol[] = New TSymbol[header.genericParameters.length]
		artifact.parameters = New TGenericTemplateParameter[header.genericParameters.length]
		For Local index:Int = 0 Until header.genericParameters.length
			Local parameterSyntax:TGenericParameterSyntax = header.genericParameters[index]
			Local parameter:TGenericTemplateParameter = New TGenericTemplateParameter
			parameter.name = parameterSyntax.nameToken.text
			parameter.ordinal = index
			If symbol.memberScope Then
				For Local candidate:TSymbol = EachIn symbol.memberScope.LookupLocal(parameter.name)
					If candidate.kind = SYMBOL_TYPE_PARAMETER Then parameterSymbols[index] = candidate; Exit
				Next
			End If
			artifact.parameters[index] = parameter
		Next
		Local inheritanceInfo:TTypeInheritanceInfo = model.InheritanceInfo(symbol)
		If inheritanceInfo Then
			For Local constraint:TGenericConstraintInfo = EachIn inheritanceInfo.constraints
				For Local parameterIndex:Int = 0 Until parameterSymbols.length
					If parameterSymbols[parameterIndex] <> constraint.parameterSymbol Then Continue
					artifact.parameters[parameterIndex].capability = constraint.capability
					artifact.parameters[parameterIndex].constraints = New TTemplateTypeReference[constraint.bounds.length]
					For Local boundIndex:Int = 0 Until constraint.bounds.length
						artifact.parameters[parameterIndex].constraints[boundIndex] = TemplateType(constraint.bounds[boundIndex], model, parameterSymbols, diagnostics)
					Next
					Exit
				Next
			Next
		End If

		Local additionalInterfaceStart:Int
		If header.extendsTypes.length Then
			Local baseType:TSemanticType = model.TypeOf(header.extendsTypes[0])
			' An explicit Object root needs no base specialization, just like an omitted base.
			If symbol.kind <> SYMBOL_TYPE Or Not IsBuiltinSemanticType(baseType, "object") Then
				artifact.baseType = New TGenericTemplateInheritanceReference
				artifact.baseType.semanticType = TemplateType(baseType, model, parameterSymbols, diagnostics)
				artifact.baseType.source = SourceLocation(header.extendsTypes[0], model)
				PopulateRuntimeInterfaceReference(artifact.baseType, baseType, model, diagnostics)
				If symbol.kind = SYMBOL_INTERFACE Then additionalInterfaceStart = 1
			End If
		End If
		Local interfaceCount:Int = header.implementedTypes.length
		If symbol.kind = SYMBOL_INTERFACE Then interfaceCount = header.extendsTypes.length - additionalInterfaceStart
		artifact.interfaces = New TGenericTemplateInheritanceReference[interfaceCount]
		For Local index:Int = 0 Until interfaceCount
			Local sourceType:TTypeReferenceSyntax
			If symbol.kind = SYMBOL_INTERFACE Then
				sourceType = header.extendsTypes[index + additionalInterfaceStart]
			Else
				sourceType = header.implementedTypes[index]
			End If
			Local reference:TGenericTemplateInheritanceReference = New TGenericTemplateInheritanceReference
			Local implementedType:TSemanticType = model.TypeOf(sourceType)
			reference.semanticType = TemplateType(implementedType, model, parameterSymbols, diagnostics)
			reference.source = SourceLocation(sourceType, model)
			PopulateRuntimeInterfaceReference(reference, implementedType, model, diagnostics)
			artifact.interfaces[index] = reference
		Next

		If symbol.memberScope Then
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If member.kind = SYMBOL_TYPE_PARAMETER Then Continue
				If member.kind = SYMBOL_FIELD Then
					Local fieldDeclaration:TVariableDeclaratorSyntax = TVariableDeclaratorSyntax(member.declaration)
					Local templateField:TGenericTemplateMember = New TGenericTemplateMember
					templateField.kind = TEMPLATE_MEMBER_FIELD
					templateField.identity = "field:" + member.name.ToLower()
					templateField.name = member.name
					templateField.visibility = member.visibility
					templateField.isReadOnly = member.isReadOnly
					templateField.metadata = TemplateMetadata(member, model)
					templateField.semanticType = TemplateType(member.declaredType, model, parameterSymbols, diagnostics)
					templateField.source = SourceLocation(member.declaration, model)
					templateField.body = TemplateMemberInitializer(fieldDeclaration, templateField, model, parameterSymbols, diagnostics)
					artifact.members :+ [templateField]
				Else If member.kind = SYMBOL_GLOBAL Then
					Local isThreadedGlobal:Int = IsThreadedGlobalMember(member, model)
					Local globalDeclaration:TVariableDeclaratorSyntax = TVariableDeclaratorSyntax(member.declaration)
					Local templateGlobal:TGenericTemplateMember = New TGenericTemplateMember
					templateGlobal.kind = TEMPLATE_MEMBER_FIELD
					If isThreadedGlobal Then templateGlobal.identity = "threaded-static:" + member.name.ToLower() Else templateGlobal.identity = "static:" + member.name.ToLower()
					templateGlobal.name = member.name
					templateGlobal.isStatic = True
					templateGlobal.visibility = member.visibility
					templateGlobal.metadata = TemplateMetadata(member, model)
					templateGlobal.semanticType = TemplateType(member.declaredType, model, parameterSymbols, diagnostics)
					templateGlobal.source = SourceLocation(member.declaration, model)
					templateGlobal.body = TemplateMemberInitializer(globalDeclaration, templateGlobal, model, parameterSymbols, diagnostics)
					artifact.members :+ [templateGlobal]
				Else If member.kind = SYMBOL_ROUTINE Then
					If member.genericArity Then
						' Method-owned generic routines are published and
						' specialized as independently owned routine artifacts.
						Continue
					End If
					Local templateMethod:TGenericTemplateMember = New TGenericTemplateMember
					templateMethod.kind = TEMPLATE_MEMBER_METHOD
					Local routineDeclaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(member.declaration)
					' Static generic member lowering is currently established for
					' Struct values. Generic Type functions still participate in the
					' existing class-slot model until that ABI is designed separately.
					templateMethod.isStatic = routineDeclaration And Not routineDeclaration.isMethod And symbol.kind = SYMBOL_STRUCT
					templateMethod.isTypeFunction = routineDeclaration And Not routineDeclaration.isMethod And symbol.kind = SYMBOL_TYPE
					If symbol.kind = SYMBOL_INTERFACE Then templateMethod.interfaceMethodKind = member.interfaceMethodKind
					templateMethod.identity = "method:" + member.name.ToLower() + "/" + member.parameters.length
					templateMethod.name = member.name
					templateMethod.visibility = member.visibility
					templateMethod.metadata = TemplateMetadata(member, model)
					templateMethod.semanticType = TemplateType(member.declaredType, model, parameterSymbols, diagnostics)
					templateMethod.parameters = New TGenericTemplateValueParameter[member.parameters.length]
					For Local index:Int = 0 Until member.parameters.length
						Local sourceParameter:TSemanticParameter = member.parameters[index]
						Local templateParameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
						If sourceParameter.symbol Then templateParameter.name = sourceParameter.symbol.name Else templateParameter.name = "arg" + index
						templateParameter.ordinal = index
						templateParameter.semanticType = TemplateType(sourceParameter.semanticType, model, parameterSymbols, diagnostics)
						templateParameter.passingMode = sourceParameter.passingMode
						templateParameter.optional = sourceParameter.optional
						If sourceParameter.symbol Then templateParameter.source = SourceLocation(sourceParameter.symbol.declaration, model)
						If sourceParameter.optional Then templateParameter.defaultValue = TemplateDefaultValue(sourceParameter, templateParameter.semanticType, model, parameterSymbols, diagnostics)
						templateMethod.parameters[index] = templateParameter
					Next
					If member.name.ToLower() = "new" Then
						templateMethod.identity = "constructor:" + TCompilerGenericSpecializationLowerer.ConstructorSignatureKey(templateMethod.parameters)
					End If
					templateMethod.body = TemplateBlock(model.BoundRoutineBody(member), model, parameterSymbols, diagnostics)
					templateMethod.source = SourceLocation(member.declaration, model)
					artifact.members :+ [templateMethod]
				Else If member.kind = SYMBOL_CONST Then
					' Const members have no specialization storage or ownership.
					' Fold their already-evaluated scalar value into every bound
					' body use; the resulting literals participate in the
					' artifact revision while the compact .i retains the public
					' Const declaration.
					Local constant:TConstantValue = model.SymbolConstantValue(member)
					If Not constant Or (constant.kind <> CONSTANT_VALUE_INTEGER And constant.kind <> CONSTANT_VALUE_FLOAT) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3033", TBccMessages.GenericTypeConstRequiresScalarNumericCompileTimeValue(member.name))]
					End If
				Else If member.kind = SYMBOL_TYPE Or member.kind = SYMBOL_STRUCT Or member.kind = SYMBOL_INTERFACE Or member.kind = SYMBOL_ENUM Then
					' Nested declarations own independent nominal/template
					' identities. They are indexed and published from their own
					' member scopes rather than copied into the outer artifact.
					Continue
				Else
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3033", TBccMessages.GenericTypeMemberUnsupportedDeclarationKind(member.name, member.KindName()))]
				End If
			Next
		End If
		If diagnostics.length > initialDiagnosticCount Then Return artifact
		If deferContentRevision Then Return artifact
		Local revisionDiagnostics:TDiagnostic[]
		artifact.contentRevision = TGenericTemplateArtifactCodec.ComputeContentRevision(artifact, revisionDiagnostics)
		For Local diagnostic:TDiagnostic = EachIn revisionDiagnostics
			diagnostics :+ [TCompilerDiagnostic.Create(diagnostic.code, diagnostic.localisedMessage)]
		Next
		Return artifact
	End Function

	Function IsThreadedGlobalMember:Int(symbol:TSymbol, model:TSemanticModel)
		If Not symbol Or Not symbol.declaration Or Not symbol.declaration.span Or Not model Or Not model.syntaxTree Or Not model.syntaxTree.source Then Return False
		Local source:TSourceText = model.syntaxTree.source
		Local start:Int = symbol.declaration.span.start
		While start > 0 And source.text[start - 1] <> 10 And source.text[start - 1] <> 13
			start :- 1
		Wend
		Local prefix:String = source.text[start..symbol.declaration.span.start].ToLower()
		Return prefix.Contains("threadedglobal")
	End Function

	Function TemplateDefaultValue:TGenericTemplateNode(sourceParameter:TSemanticParameter, targetType:TTemplateTypeReference, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int = TEMPLATE_PARAMETER_OWNER_TYPE)
		Local parameterName:String = "<unnamed>"
		If sourceParameter And sourceParameter.symbol Then parameterName = sourceParameter.symbol.name
		If Not sourceParameter Or Not sourceParameter.defaultValue Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3069", TBccMessages.GenericOptionalGenericParameterEvaluatedConstantDefault(parameterName))]
			Return Null
		End If
		Local constant:TConstantValue = sourceParameter.defaultValue
		If constant.kind = CONSTANT_VALUE_CALLABLE Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3069", TBccMessages.GenericOptionalGenericParameterRequiresNumericStringEnumNullConstant(parameterName))]
			Return Null
		End If
		If constant.kind <> CONSTANT_VALUE_INTEGER And constant.kind <> CONSTANT_VALUE_FLOAT And constant.kind <> CONSTANT_VALUE_STRING And constant.kind <> CONSTANT_VALUE_NULL Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3069", TBccMessages.GenericOptionalGenericParameterUnsupportedConstantDefault(parameterName))]
			Return Null
		End If
		Local literal:TGenericTemplateNode = New TGenericTemplateNode
		literal.kind = TEMPLATE_NODE_LITERAL
		If constant.kind = CONSTANT_VALUE_STRING Then
			literal.identity = "string-code-units"
			literal.valueText = EncodeStringCodeUnits(constant.stringValue)
		Else
			literal.valueText = constant.DisplayValue()
		End If
		If sourceParameter.symbol Then literal.source = SourceLocation(sourceParameter.symbol.declaration, model)
		If constant.kind <> CONSTANT_VALUE_NULL Then
			literal.semanticType = targetType
			Return literal
		End If
		literal.semanticType = TemplateType(constant.semanticType, model, parameters, diagnostics, parameterOwner)
		Local conversion:TGenericTemplateNode = New TGenericTemplateNode
		conversion.kind = TEMPLATE_NODE_CONVERSION
		conversion.semanticType = targetType
		conversion.source = literal.source
		conversion.children = [literal]
		Return conversion
	End Function

	Function TemplateResolvedCallArgument:TGenericTemplateNode(argument:TBoundExpression, index:Int, resolved:TResolvedCall, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int, localRoutineContext:TCompilerGenericLocalRoutineContext)
		If argument And Not TBoundOmittedArgumentExpression(argument) Then
			Return TemplateExpression(argument, model, parameters, diagnostics, parameterOwner, localRoutineContext)
		End If
		If Not resolved Or Not resolved.routine Or index < 0 Or index >= resolved.routine.parameters.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3069", TBccMessages.GenericOmittedGenericTemplateCallArgumentResolvedParameter())]
			Return Null
		End If
		Local sourceParameter:TSemanticParameter = resolved.routine.parameters[index]
		If Not sourceParameter.optional Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3069", TBccMessages.GenericOmittedGenericTemplateCallArgumentNotOptional(index))]
			Return Null
		End If
		Local targetSemanticType:TSemanticType = sourceParameter.semanticType
		If index < resolved.parameterTypes.length And resolved.parameterTypes[index] Then targetSemanticType = resolved.parameterTypes[index]
		Local targetType:TTemplateTypeReference = TemplateType(targetSemanticType, model, parameters, diagnostics, parameterOwner)
		Return TemplateDefaultValue(sourceParameter, targetType, model, parameters, diagnostics, parameterOwner)
	End Function

	Function BuildRoutine:TGenericTemplateArtifact(model:TSemanticModel, symbol:TSymbol, definingModuleIdentity:String, languageLinkageRevision:String, diagnostics:TCompilerDiagnostic[] Var, deferContentRevision:Int = False)
		Local initialDiagnosticCount:Int = diagnostics.length
		Local declaration:TRoutineDeclarationSyntax
		If symbol Then declaration = TRoutineDeclarationSyntax(symbol.declaration)
		If Not model Or Not symbol Or symbol.kind <> SYMBOL_ROUTINE Or Not declaration Or symbol.genericArity <= 0 Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3030", TBccMessages.GenericSourceGenericRoutineSymbolRequiredBuildTemplateArtifact())]
			Return Null
		End If
		Local owner:TSymbol
		If declaration.isMethod And symbol.containingScope Then owner = symbol.containingScope.owner
		Local ownerDeclaration:TTypeDeclarationSyntax
		Local ownerArity:Int
		If owner Then ownerDeclaration = TTypeDeclarationSyntax(owner.declaration)
		If ownerDeclaration And ownerDeclaration.header Then ownerArity = ownerDeclaration.header.genericParameters.length
		If declaration.isMethod And (Not owner Or (owner.kind <> SYMBOL_TYPE And owner.kind <> SYMBOL_STRUCT And owner.kind <> SYMBOL_INTERFACE)) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3032", TBccMessages.GenericMethodsRequireContainingTypeStructInterface())]
			Return Null
		End If
		If Not definingModuleIdentity.length Then definingModuleIdentity = model.moduleName
		If Not definingModuleIdentity.length And model.syntaxTree And model.syntaxTree.source Then definingModuleIdentity = "source:" + model.syntaxTree.source.path

		Local artifact:TGenericTemplateArtifact = New TGenericTemplateArtifact
		artifact.identity = New TGenericTemplateIdentity
		artifact.identity.moduleName = definingModuleIdentity
		artifact.identity.qualifiedName = symbol.QualifiedName()
		artifact.identity.arity = symbol.genericArity
		artifact.identity.declarationKind = GENERIC_DECLARATION_ROUTINE
		artifact.languageLinkageRevision = languageLinkageRevision
		artifact.visibility = symbol.visibility
		artifact.isAbstract = symbol.isAbstract
		artifact.isMethod = declaration.isMethod
		If owner And owner.kind = SYMBOL_STRUCT Then artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT
		If owner And owner.kind = SYMBOL_INTERFACE Then artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE
		If owner Then
			artifact.containingParameters = New TGenericTemplateParameter[ownerArity]
			For Local ownerIndex:Int = 0 Until artifact.containingParameters.length
				Local ownerParameter:TGenericTemplateParameter = New TGenericTemplateParameter
				ownerParameter.name = ownerDeclaration.header.genericParameters[ownerIndex].nameToken.text
				ownerParameter.ordinal = ownerIndex
				artifact.containingParameters[ownerIndex] = ownerParameter
			Next
		End If

		Local containingParameterSymbols:TSymbol[] = New TSymbol[artifact.containingParameters.length]
		For Local ownerIndex:Int = 0 Until artifact.containingParameters.length
			For Local candidate:TSymbol = EachIn owner.memberScope.LookupLocal(artifact.containingParameters[ownerIndex].name)
				If candidate.kind = SYMBOL_TYPE_PARAMETER Then containingParameterSymbols[ownerIndex] = candidate; Exit
			Next
		Next
		Local routineParameterSymbols:TSymbol[] = New TSymbol[symbol.genericArity]
		artifact.parameters = New TGenericTemplateParameter[symbol.genericArity]
		For Local parameterIndex:Int = 0 Until declaration.signature.genericParameters.length
			Local parameterSyntax:TGenericParameterSyntax = declaration.signature.genericParameters[parameterIndex]
			Local parameter:TGenericTemplateParameter = New TGenericTemplateParameter
			parameter.name = parameterSyntax.nameToken.text
			parameter.ordinal = parameterIndex
			artifact.parameters[parameterIndex] = parameter
			If symbol.memberScope Then
				For Local candidate:TSymbol = EachIn symbol.memberScope.LookupLocal(parameter.name)
					If candidate.kind = SYMBOL_TYPE_PARAMETER Then routineParameterSymbols[parameterIndex] = candidate; Exit
				Next
			End If
		Next
		Local parameterSymbols:TSymbol[] = containingParameterSymbols + routineParameterSymbols
		Local templateParameterOwner:Int = TEMPLATE_PARAMETER_OWNER_ROUTINE
		If artifact.isMethod Then templateParameterOwner = TEMPLATE_PARAMETER_OWNER_MIXED
		If owner Then
			Local ownerInheritance:TTypeInheritanceInfo = model.InheritanceInfo(owner)
			If ownerInheritance Then
				For Local constraint:TGenericConstraintInfo = EachIn ownerInheritance.constraints
					For Local ownerIndex:Int = 0 Until containingParameterSymbols.length
						If containingParameterSymbols[ownerIndex] <> constraint.parameterSymbol Then Continue
						artifact.containingParameters[ownerIndex].capability = constraint.capability
						artifact.containingParameters[ownerIndex].constraints = New TTemplateTypeReference[constraint.bounds.length]
						For Local boundIndex:Int = 0 Until constraint.bounds.length
							artifact.containingParameters[ownerIndex].constraints[boundIndex] = TemplateType(constraint.bounds[boundIndex], model, parameterSymbols, diagnostics, templateParameterOwner)
						Next
						Exit
					Next
				Next
			End If
			If Not owner.memberScope Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericMethodContainingOwnerBoundMemberLayout())]
			Else If ownerArity Then
				' Constructed generic owners receive their concrete field ABI
				' from the canonical owner specialization. Their open template
				' fields deliberately do not claim one ordinary linkage name.
				For Local ownerMember:TSymbol = EachIn owner.memberScope.declaredSymbols
					If ownerMember.kind <> SYMBOL_FIELD Then Continue
					Local containingField:TGenericTemplateMember = New TGenericTemplateMember
					containingField.kind = TEMPLATE_MEMBER_FIELD
					Local fieldReference:TTemplateSymbolReference = SymbolReference(ownerMember, model)
					containingField.identity = "field:" + fieldReference.StableName()
					containingField.name = ownerMember.name
					containingField.visibility = ownerMember.visibility
					containingField.metadata = TemplateMetadata(ownerMember, model)
					containingField.semanticType = TemplateType(ownerMember.declaredType, model, parameterSymbols, diagnostics, templateParameterOwner)
					containingField.source = SourceLocation(ownerMember.declaration, model)
					artifact.containingFields :+ [containingField]
				Next
			Else If owner.kind <> SYMBOL_INTERFACE
				AppendContainingFields(owner.declaredType, model, parameterSymbols, diagnostics, templateParameterOwner, definingModuleIdentity, languageLinkageRevision, artifact.containingFields, New TMap, 0)
			End If
		End If
		If owner Then
			If ownerArity = 0 Then
				artifact.containingType = TemplateType(owner.declaredType, model, parameterSymbols, diagnostics, templateParameterOwner)
				If artifact.containingType And Not artifact.containingType.runtimeAbiName.length Then
					artifact.containingType.runtimeAbiName = TCompilerDirectMethodAbi.OwnerAbiName(model, owner)
					If owner.kind = SYMBOL_STRUCT Then
						artifact.containingType.runtimeKind = TEMPLATE_RUNTIME_STRUCT
					Else If owner.kind = SYMBOL_INTERFACE Then
						artifact.containingType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE
					Else
						artifact.containingType.runtimeKind = TEMPLATE_RUNTIME_CLASS
					End If
				End If
			Else
				artifact.containingType = New TTemplateTypeReference
				artifact.containingType.kind = TEMPLATE_TYPE_NAMED
				artifact.containingType.moduleName = owner.originModule
				If Not artifact.containingType.moduleName.length Then artifact.containingType.moduleName = model.moduleName
			If IsLocalPrivateGenericType(owner) Then artifact.containingType.moduleName = PrivateTypeTemplateModule(model)
				artifact.containingType.symbolName = owner.QualifiedName()
				artifact.containingType.arguments = New TTemplateTypeReference[artifact.containingParameters.length]
				For Local ownerIndex:Int = 0 Until artifact.containingType.arguments.length
					Local ownerArgument:TTemplateTypeReference = New TTemplateTypeReference
					ownerArgument.kind = TEMPLATE_TYPE_PARAMETER
					ownerArgument.parameterOwner = TEMPLATE_PARAMETER_OWNER_TYPE
					ownerArgument.parameterIndex = ownerIndex
					artifact.containingType.arguments[ownerIndex] = ownerArgument
				Next
			End If
		End If
		PopulateRoutineConstraints(artifact.parameters, symbol, model, parameterSymbols, diagnostics, templateParameterOwner)

		Local member:TGenericTemplateMember = New TGenericTemplateMember
		member.kind = TEMPLATE_MEMBER_METHOD
		member.identity = "routine:" + symbol.name.ToLower() + "/" + symbol.parameters.length
		member.name = symbol.name
		member.visibility = symbol.visibility
		member.interfaceMethodKind = symbol.interfaceMethodKind
		member.metadata = TemplateMetadata(symbol, model)
		member.semanticType = TemplateType(symbol.declaredType, model, parameterSymbols, diagnostics, templateParameterOwner)
		member.parameters = New TGenericTemplateValueParameter[symbol.parameters.length]
		For Local index:Int = 0 Until symbol.parameters.length
			Local sourceParameter:TSemanticParameter = symbol.parameters[index]
			Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
			If sourceParameter.symbol Then parameter.name = sourceParameter.symbol.name Else parameter.name = "arg" + index
			parameter.ordinal = index
			parameter.semanticType = TemplateType(sourceParameter.semanticType, model, parameterSymbols, diagnostics, templateParameterOwner)
			parameter.passingMode = sourceParameter.passingMode
			parameter.optional = sourceParameter.optional
			If sourceParameter.symbol Then parameter.source = SourceLocation(sourceParameter.symbol.declaration, model)
			If sourceParameter.optional Then parameter.defaultValue = TemplateDefaultValue(sourceParameter, parameter.semanticType, model, parameterSymbols, diagnostics, templateParameterOwner)
			member.parameters[index] = parameter
		Next
		If Not symbol.isAbstract Then member.body = TemplateBlock(model.BoundRoutineBody(symbol), model, parameterSymbols, diagnostics, templateParameterOwner)
		member.source = SourceLocation(symbol.declaration, model)
		artifact.members = [member]
		artifact.identity.signatureKey = RoutineSignatureKey(member, artifact.parameters)
		If diagnostics.length > initialDiagnosticCount Then Return artifact
		If deferContentRevision Then Return artifact
		Local revisionDiagnostics:TDiagnostic[]
		artifact.contentRevision = TGenericTemplateArtifactCodec.ComputeContentRevision(artifact, revisionDiagnostics)
		For Local diagnostic:TDiagnostic = EachIn revisionDiagnostics
			diagnostics :+ [TCompilerDiagnostic.Create(diagnostic.code, diagnostic.localisedMessage)]
		Next
		Return artifact
	End Function

	Function AppendContainingFields(ownerType:TSemanticType, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int, definingModuleIdentity:String, languageLinkageRevision:String, fields:TGenericTemplateMember[] Var, visited:TMap, depth:Int)
		If depth > 64 Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericMethodOwnerInheritanceExceedsSupportedDepth())]
			Return
		End If
		Local named:TNamedSemanticType = TNamedSemanticType(ownerType)
		If Not named Or Not named.symbol Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericMethodOwnerInheritanceRequiresResolvedOrdinaryType())]
			Return
		End If
		If named.symbol.kind = SYMBOL_STRUCT Then
			If depth Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericStructGenericMethodOwnersBaseType())]
		Else If named.symbol.kind <> SYMBOL_TYPE Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericMethodOwnerInheritanceRequiresTypePrefixLayout())]
			Return
		End If
		Local key:String = named.symbol.originModule.ToLower() + "::" + named.symbol.QualifiedName().ToLower()
		If visited.Contains(key) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericMethodOwnerInheritanceContainsRecursiveLayout())]
			Return
		End If
		visited.Insert(key, named.symbol)

		Local substitutions:TMap = TCompilerGenericInheritance.TypeSubstitutions(named)
		Local inheritance:TTypeInheritanceInfo = model.InheritanceInfo(named.symbol)
		If inheritance Then
			For Local edge:TInheritanceEdge = EachIn inheritance.baseEdges
				If Not edge Or edge.isImplicit Then Continue
				Local baseType:TSemanticType = TGenericRoutineInference.Substitute(edge.semanticType, substitutions)
				' Imported interfaces spell out the implicit Object root, which adds no fields.
				If IsBuiltinSemanticType(baseType, "object") Then Continue
				AppendContainingFields(baseType, model, parameters, diagnostics, parameterOwner, definingModuleIdentity, languageLinkageRevision, fields, visited, depth + 1)
			Next
		End If

		Local ownerAbiName:String
		If named.symbol.genericArity Or named.typeArguments.length Then
			ownerAbiName = ClosedGenericOwnerAbiName(named, model, parameters, diagnostics, parameterOwner, definingModuleIdentity, languageLinkageRevision)
		Else
			ownerAbiName = TCompilerDirectMethodAbi.OwnerAbiName(model, named.symbol)
		End If
		If named.symbol.memberScope Then
			For Local ownerMember:TSymbol = EachIn named.symbol.memberScope.declaredSymbols
				If ownerMember.kind <> SYMBOL_FIELD Then Continue
				Local containingField:TGenericTemplateMember = New TGenericTemplateMember
				containingField.kind = TEMPLATE_MEMBER_FIELD
				Local fieldReference:TTemplateSymbolReference = SymbolReference(ownerMember, model)
				containingField.identity = "field:" + fieldReference.StableName()
				containingField.name = ownerMember.name
				containingField.linkageName = ContainingFieldLinkageName(named.symbol, ownerMember, model, ownerAbiName)
				If Not containingField.linkageName.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericMethodOwnerFieldStableLanguageLinkageIdentity(ownerMember.name))]
				End If
				containingField.visibility = ownerMember.visibility
				containingField.metadata = TemplateMetadata(ownerMember, model)
				Local fieldType:TSemanticType = TGenericRoutineInference.Substitute(ownerMember.declaredType, substitutions)
				containingField.semanticType = TemplateType(fieldType, model, parameters, diagnostics, parameterOwner)
				containingField.source = SourceLocation(ownerMember.declaration, model)
				fields :+ [containingField]
			Next
		End If
		visited.Remove(key)
	End Function

	Function ClosedGenericOwnerAbiName:String(named:TNamedSemanticType, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int, definingModuleIdentity:String, languageLinkageRevision:String)
		If Not named Or Not named.symbol Then Return ""
		Local templateArtifact:TGenericTemplateArtifact = named.symbol.genericTemplateArtifact
		If Not templateArtifact And Not named.symbol.isImported Then
			Local artifactDiagnostics:TCompilerDiagnostic[]
			templateArtifact = Build(model, named.symbol, definingModuleIdentity, languageLinkageRevision, artifactDiagnostics)
			diagnostics :+ artifactDiagnostics
			If templateArtifact Then named.symbol.genericTemplateArtifact = templateArtifact
		End If
		If Not templateArtifact Or Not templateArtifact.identity Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericConstructedGenericMethodOwnerBaseCanonicalTemplateArtifact(named.DisplayName()))]
			Return ""
		End If
		If named.typeArguments.length <> templateArtifact.parameters.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericConstructedGenericMethodOwnerBaseIncompatibleCanonicalArguments(named.DisplayName()))]
			Return ""
		End If
		Local arguments:TTemplateTypeReference[] = New TTemplateTypeReference[named.typeArguments.length]
		For Local index:Int = 0 Until arguments.length
			arguments[index] = TemplateType(named.typeArguments[index], model, parameters, diagnostics, parameterOwner)
			If Not arguments[index] Then Return ""
		Next
		Local specializationKey:TCanonicalSpecializationKey = New TCanonicalSpecializationKey
		specializationKey.templateIdentity = templateArtifact.identity
		specializationKey.typeArguments = arguments
		specializationKey.languageIdentityConfiguration = "language=" + languageLinkageRevision.ToLower()
		Local identityDigest:String = TCompilerStableDigest.Sha256(specializationKey.CanonicalName())
		Return TGenericSpecializationRegistry.ReadableAbiNameFor(templateArtifact, specializationKey, identityDigest)
	End Function

	Function ContainingFieldLinkageName:String(owner:TSymbol, memberSymbol:TSymbol, model:TSemanticModel, ownerAbiName:String = "")
		If Not owner Or Not memberSymbol Then Return ""
		If memberSymbol.externalName.length Then Return memberSymbol.externalName
		If Not ownerAbiName.length Then
			If owner.isImported Then
				ownerAbiName = owner.externalName
			Else If owner.visibility = VISIBILITY_PUBLIC Then
				ownerAbiName = TCompilerAbiNamer.ClassName(model, owner, "")
			End If
		End If
		If Not ownerAbiName.length Then Return ""
		Return TCompilerAbiNamer.FieldName(ownerAbiName, memberSymbol.name)
	End Function

	Function PopulateRoutineConstraints(parameters:TGenericTemplateParameter[], routine:TSymbol, model:TSemanticModel, parameterSymbols:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int)
		For Local constraint:TGenericConstraintInfo = EachIn routine.genericConstraints
			Local index:Int = TTypeResolver.RoutineTypeParameterOrdinal(constraint.parameterSymbol, routine)
			If index < 0 Or index >= parameters.length Then Continue
			Local parameter:TGenericTemplateParameter = parameters[index]
			parameter.capability = constraint.capability
			For Local bound:TSemanticType = EachIn constraint.bounds
				parameter.constraints :+ [TemplateType(bound, model, parameterSymbols, diagnostics, parameterOwner)]
			Next
		Next
	End Function

	Function RoutineSignatureKey:String(member:TGenericTemplateMember, genericParameters:TGenericTemplateParameter[])
		If Not member Then Return ""
		Local result:String = "result=" + TemplateSignatureType(member.semanticType) + ";parameters="
		For Local index:Int = 0 Until member.parameters.length
			If index Then result :+ ","
			result :+ member.parameters[index].passingMode + ":" + TemplateSignatureType(member.parameters[index].semanticType)
		Next
		Local constraints:String
		For Local index:Int = 0 Until genericParameters.length
			Local parameter:TGenericTemplateParameter = genericParameters[index]
			If Not parameter.capability And Not parameter.constraints.length Then Continue
			constraints :+ ";" + index + "=" + parameter.capability
			Local bounds:String[]
			For Local bound:TTemplateTypeReference = EachIn parameter.constraints
				bounds :+ [TemplateSignatureType(bound)]
			Next
			TGenericSpecializationRegistry.SortDependencyIdentities(bounds)
			Local previous:String
			For Local boundName:String = EachIn bounds
				If boundName = previous Then Continue
				constraints :+ ":" + boundName.length + ":" + boundName
				previous = boundName
			Next
		Next
		If constraints.length Then result :+ ";generic-arity=" + genericParameters.length + constraints
		Return result
	End Function

	Function SymbolRoutineSignatureKey:String(model:TSemanticModel, symbol:TSymbol)
		If Not model Or Not symbol Or symbol.kind <> SYMBOL_ROUTINE Or symbol.genericArity <= 0 Then Return ""
		Local declaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(symbol.declaration)
		If Not declaration Then Return ""
		Local containingSymbols:TSymbol[] = New TSymbol[0]
		If declaration.isMethod And symbol.containingScope And symbol.containingScope.owner Then
			Local owner:TSymbol = symbol.containingScope.owner
			Local ownerDeclaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(owner.declaration)
			If ownerDeclaration And ownerDeclaration.header Then
				containingSymbols = New TSymbol[ownerDeclaration.header.genericParameters.length]
				For Local ownerIndex:Int = 0 Until containingSymbols.length
					Local ownerName:String = ownerDeclaration.header.genericParameters[ownerIndex].nameToken.text
					For Local candidate:TSymbol = EachIn owner.memberScope.LookupLocal(ownerName)
						If candidate.kind = SYMBOL_TYPE_PARAMETER Then containingSymbols[ownerIndex] = candidate; Exit
					Next
				Next
			End If
		End If
		Local routineSymbols:TSymbol[] = New TSymbol[symbol.genericArity]
		For Local index:Int = 0 Until declaration.signature.genericParameters.length
			Local name:String = declaration.signature.genericParameters[index].nameToken.text
			If symbol.memberScope Then
				For Local candidate:TSymbol = EachIn symbol.memberScope.LookupLocal(name)
					If candidate.kind = SYMBOL_TYPE_PARAMETER Then routineSymbols[index] = candidate; Exit
				Next
			End If
		Next
		Local parameterSymbols:TSymbol[] = containingSymbols + routineSymbols
		Local parameterOwner:Int = TEMPLATE_PARAMETER_OWNER_ROUTINE
		If declaration.isMethod Then parameterOwner = TEMPLATE_PARAMETER_OWNER_MIXED
		Local ignored:TCompilerDiagnostic[]
		Local member:TGenericTemplateMember = New TGenericTemplateMember
		member.semanticType = TemplateType(symbol.declaredType, model, parameterSymbols, ignored, parameterOwner)
		member.parameters = New TGenericTemplateValueParameter[symbol.parameters.length]
		For Local index:Int = 0 Until symbol.parameters.length
			Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
			parameter.passingMode = symbol.parameters[index].passingMode
			parameter.semanticType = TemplateType(symbol.parameters[index].semanticType, model, parameterSymbols, ignored, parameterOwner)
			member.parameters[index] = parameter
		Next
		Local genericParameters:TGenericTemplateParameter[]
		If symbol.genericConstraints.length Then
			genericParameters = New TGenericTemplateParameter[symbol.genericArity]
			For Local index:Int = 0 Until genericParameters.length
				genericParameters[index] = New TGenericTemplateParameter
			Next
			PopulateRoutineConstraints(genericParameters, symbol, model, parameterSymbols, ignored, parameterOwner)
		End If
		If ignored.length Then Return ""
		Return RoutineSignatureKey(member, genericParameters)
	End Function

	Function TemplateSignatureType:String(value:TTemplateTypeReference)
		If Not value Then Return "void"
		Return value.CanonicalName()
	End Function

	Function TemplateType:TTemplateTypeReference(value:TSemanticType, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int = TEMPLATE_PARAMETER_OWNER_TYPE)
		If Not value Then Return Null
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(value)
		If builtin Then
			Local result:TTemplateTypeReference = New TTemplateTypeReference
			result.kind = TEMPLATE_TYPE_BUILTIN
			result.symbolName = builtin.name
			Return result
		End If
		Local typeParameter:TTypeParameterSemanticType = TTypeParameterSemanticType(value)
		If typeParameter Then
			Local fallbackIndex:Int = -1
			Local fallbackCount:Int
			For Local index:Int = 0 Until parameters.length
				If Not parameters[index] Or Not typeParameter.symbol Or parameters[index].name.ToLower() <> typeParameter.symbol.name.ToLower() Then Continue
				If parameters[index].originModule.length And typeParameter.symbol.originModule.length And parameters[index].originModule.ToLower() <> typeParameter.symbol.originModule.ToLower() Then Continue
				If parameters[index].originPath.length And typeParameter.symbol.originPath.length And parameters[index].originPath.Replace("\", "/").ToLower() <> typeParameter.symbol.originPath.Replace("\", "/").ToLower() Then Continue
				fallbackIndex = index
				fallbackCount :+ 1
			Next
			For Local index:Int = 0 Until parameters.length
				Local ownsParameter:Int = parameters[index] = typeParameter.symbol
				' Reconstructed inherited/closed semantic types can carry a fresh
				' symbol object for the same declared parameter. Its qualified source
				' identity is authoritative when pointer identity is unavailable.
				If Not ownsParameter And parameters[index] And typeParameter.symbol And parameters[index].QualifiedName().ToLower() = typeParameter.symbol.QualifiedName().ToLower() Then
					ownsParameter = True
					If parameters[index].originModule.length And typeParameter.symbol.originModule.length And parameters[index].originModule.ToLower() <> typeParameter.symbol.originModule.ToLower() Then ownsParameter = False
					If parameters[index].originPath.length And typeParameter.symbol.originPath.length And parameters[index].originPath.Replace("\", "/").ToLower() <> typeParameter.symbol.originPath.Replace("\", "/").ToLower() Then ownsParameter = False
				End If
				If Not ownsParameter And fallbackCount = 1 And fallbackIndex = index Then ownsParameter = True
				If ownsParameter Then
					Local result:TTemplateTypeReference = New TTemplateTypeReference
					result.kind = TEMPLATE_TYPE_PARAMETER
					If parameterOwner = TEMPLATE_PARAMETER_OWNER_MIXED Then
						Local owner:TSymbol
						If parameters[index].containingScope Then owner = parameters[index].containingScope.owner
						If owner And owner.kind = SYMBOL_ROUTINE Then result.parameterOwner = TEMPLATE_PARAMETER_OWNER_ROUTINE Else result.parameterOwner = TEMPLATE_PARAMETER_OWNER_TYPE
						result.parameterIndex = 0
						For Local earlier:Int = 0 Until index
							Local earlierOwner:TSymbol
							If parameters[earlier] And parameters[earlier].containingScope Then earlierOwner = parameters[earlier].containingScope.owner
							Local earlierParameterOwner:Int = TEMPLATE_PARAMETER_OWNER_TYPE
							If earlierOwner And earlierOwner.kind = SYMBOL_ROUTINE Then earlierParameterOwner = TEMPLATE_PARAMETER_OWNER_ROUTINE
							If earlierParameterOwner = result.parameterOwner Then result.parameterIndex :+ 1
						Next
					Else
						result.parameterIndex = index
						result.parameterOwner = parameterOwner
					End If
					Return result
				End If
			Next
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3034", TBccMessages.GenericUnownedTypeParameterGenericTemplate(typeParameter.DisplayName()))]
			Return Null
		End If
		Local named:TNamedSemanticType = TNamedSemanticType(value)
		If named Then
			Local result:TTemplateTypeReference = New TTemplateTypeReference
			result.kind = TEMPLATE_TYPE_NAMED
			If named.symbol Then
				result.moduleName = named.symbol.originModule
				If IsLocalPrivateGenericType(named.symbol) Then result.moduleName = PrivateTypeTemplateModule(model)
				' Prefer the generic artifact's canonical declaration owner.  Quoted
				' source imports can otherwise acquire a second identity from their
				' relative import path when nested closed types are reconstructed.
				If named.symbol.genericTemplateArtifact And named.symbol.genericTemplateArtifact.identity Then result.moduleName = named.symbol.genericTemplateArtifact.identity.moduleName
				If Not result.moduleName.length And named.symbol.isImported And named.symbol.originPath.length Then result.moduleName = "source:" + named.symbol.originPath.Replace("\", "/")
				If Not result.moduleName.length Then result.moduleName = model.moduleName
				' Include files contribute declarations to this model; their originPath
				' remains source provenance, not a distinct canonical code owner.
				If Not result.moduleName.length And model.syntaxTree And model.syntaxTree.source Then result.moduleName = "source:" + model.syntaxTree.source.path.Replace("\", "/")
				If Not result.moduleName.length And named.symbol.originPath.length Then result.moduleName = "source:" + named.symbol.originPath.Replace("\", "/")
				result.symbolName = named.symbol.QualifiedName()
				' Generic named values still have a concrete runtime category even
				' though their specialization ABI is assigned later. Preserve that
				' category so deferred overload selection can apply Object widening
				' to closed generic classes and interfaces without mistaking Structs
				' for managed references.
				If named.symbol.kind = SYMBOL_INTERFACE Then
					result.runtimeKind = TEMPLATE_RUNTIME_INTERFACE
				Else If named.symbol.kind = SYMBOL_STRUCT Then
					result.runtimeKind = TEMPLATE_RUNTIME_STRUCT
				Else If named.symbol.kind = SYMBOL_TYPE Then
					result.runtimeKind = TEMPLATE_RUNTIME_CLASS
				End If
				If named.symbol.kind = SYMBOL_ENUM Then
					result.runtimeKind = TEMPLATE_RUNTIME_ENUM
					If named.symbol.isImported And named.symbol.externalName.length Then
						result.runtimeAbiName = named.symbol.externalName
					Else
						result.runtimeAbiName = TCompilerDirectMethodAbi.OwnerAbiName(model, named.symbol)
					End If
					result.runtimeValueType = EnumUnderlyingTypeName(named.symbol, model)
					If Not result.runtimeValueType.length Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC3034", TBccMessages.GenericEnumTypeUnsupportedIntegralValueType(named.symbol.QualifiedName()))]
				Else If named.symbol.genericArity = 0 And named.typeArguments.length = 0 And (named.symbol.kind = SYMBOL_TYPE Or named.symbol.kind = SYMBOL_INTERFACE Or named.symbol.kind = SYMBOL_STRUCT) Then
					If named.symbol.isImported And named.symbol.externalName.length Then
						result.runtimeAbiName = named.symbol.externalName
					Else If Not named.symbol.isImported Then
						' A template implementation is emitted in a separate C
						' unit even when its ordinary runtime type is private to
						' the current source. Publish the same deterministic ABI
						' identity into the template type reference that the
						' owning application/module IR will select below.
						result.runtimeAbiName = TCompilerDirectMethodAbi.OwnerAbiName(model, named.symbol)
					End If
					If result.runtimeAbiName.length Then
						If named.symbol.kind = SYMBOL_INTERFACE Then
							result.runtimeKind = TEMPLATE_RUNTIME_INTERFACE
						Else If named.symbol.kind = SYMBOL_STRUCT Then
							result.runtimeKind = TEMPLATE_RUNTIME_STRUCT
						Else
							result.runtimeKind = TEMPLATE_RUNTIME_CLASS
						End If
					End If
				End If
			End If
			result.arguments = New TTemplateTypeReference[named.typeArguments.length]
			For Local index:Int = 0 Until named.typeArguments.length
				result.arguments[index] = TemplateType(named.typeArguments[index], model, parameters, diagnostics, parameterOwner)
			Next
			Return result
		End If
		Local pointer:TPointerSemanticType = TPointerSemanticType(value)
		If pointer Then
			Local result:TTemplateTypeReference = New TTemplateTypeReference
			result.kind = TEMPLATE_TYPE_POINTER
			result.elementType = TemplateType(pointer.elementType, model, parameters, diagnostics, parameterOwner)
			Return result
		End If
		Local arrayType:TArraySemanticType = TArraySemanticType(value)
		If arrayType Then
			Local result:TTemplateTypeReference = New TTemplateTypeReference
			result.kind = TEMPLATE_TYPE_ARRAY
			result.rank = arrayType.rank
			result.elementType = TemplateType(arrayType.elementType, model, parameters, diagnostics, parameterOwner)
			Return result
		End If
		Local staticArrayType:TStaticArraySemanticType = TStaticArraySemanticType(value)
		If staticArrayType Then
			Local result:TTemplateTypeReference = New TTemplateTypeReference
			result.kind = TEMPLATE_TYPE_STATIC_ARRAY
			result.staticArrayLength = staticArrayType.length
			If result.staticArrayLength <= 0 And staticArrayType.boundSyntax And staticArrayType.boundSyntax.lengthExpression Then
				Local lengthValue:TConstantValue = TConstantEvaluator.EvaluateExpressionValue(model, staticArrayType.boundSyntax.lengthExpression)
				If lengthValue And lengthValue.kind = CONSTANT_VALUE_INTEGER Then result.staticArrayLength = lengthValue.integerValue
			End If
			result.elementType = TemplateType(staticArrayType.elementType, model, parameters, diagnostics, parameterOwner)
			Return result
		End If
		Local closureType:TClosureSemanticType = TClosureSemanticType(value)
		If closureType And closureType.signature Then
			Local result:TTemplateTypeReference = New TTemplateTypeReference
			result.kind = TEMPLATE_TYPE_CLOSURE
			result.elementType = TemplateType(closureType.signature.returnType, model, parameters, diagnostics, parameterOwner)
			result.arguments = New TTemplateTypeReference[closureType.signature.parameterTypes.length]
			result.callableParameterModes = closureType.signature.parameterModes[..]
			result.callableParameterNames = closureType.parameterNames[..]
			For Local index:Int = 0 Until closureType.signature.parameterTypes.length
				result.arguments[index] = TemplateType(closureType.signature.parameterTypes[index], model, parameters, diagnostics, parameterOwner)
			Next
			Return result
		End If
		Local callableType:TCallableSemanticType = TCallableSemanticType(value)
		If callableType Then
			Local result:TTemplateTypeReference = New TTemplateTypeReference
			result.kind = TEMPLATE_TYPE_CALLABLE
			result.elementType = TemplateType(callableType.returnType, model, parameters, diagnostics, parameterOwner)
			result.arguments = New TTemplateTypeReference[callableType.parameterTypes.length]
			result.callableParameterModes = callableType.parameterModes[..]
			For Local index:Int = 0 Until callableType.parameterTypes.length
				result.arguments[index] = TemplateType(callableType.parameterTypes[index], model, parameters, diagnostics, parameterOwner)
			Next
			Return result
		End If
		diagnostics :+ [TCompilerDiagnostic.Create("BMXC3035", TBccMessages.GenericSemanticTypeBeRepresentedTemplateArtifactVersion(value.DisplayName(), GENERIC_TEMPLATE_FORMAT_VERSION))]
		Return Null
	End Function

	Function EnumUnderlyingTypeName:String(symbol:TSymbol, model:TSemanticModel)
		If Not symbol Or symbol.kind <> SYMBOL_ENUM Or Not model Then Return ""
		Local underlying:TSemanticType = model.BuiltinType("Int")
		If symbol.isImported And symbol.interfaceRecord And symbol.interfaceRecord.baseTypeSyntax Then
			underlying = model.TypeOf(symbol.interfaceRecord.baseTypeSyntax)
		Else
			Local declaration:TEnumDeclarationSyntax = TEnumDeclarationSyntax(symbol.declaration)
			If declaration And declaration.underlyingType Then underlying = model.TypeOf(declaration.underlyingType)
		End If
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(underlying)
		If Not builtin Then Return ""
		If Not TCompilerGenericSpecializationLowerer.EnumValueTypeSupported(builtin.name) Then Return ""
		Return builtin.name.ToLower()
	End Function

	Function TemplateEachInOperation:TGenericTemplateNode(resolved:TResolvedCall, receiverType:TSemanticType, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int, source:TTemplateSourceLocation)
		If Not resolved Or Not resolved.routine Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericInterfaceEachinMissingBoundProtocolOperation())]
			Return Null
		End If
		Local result:TGenericTemplateNode = New TGenericTemplateNode
		result.kind = TEMPLATE_NODE_CALL
		result.valueText = resolved.routine.name
		result.referencedSymbol = SymbolReference(resolved.routine, model)
		result.semanticType = TemplateType(resolved.returnType, model, parameters, diagnostics, parameterOwner)
		result.source = source
		Local receiver:TGenericTemplateNode = New TGenericTemplateNode
		receiver.kind = TEMPLATE_NODE_DECLARATION
		receiver.valueText = "eachin-protocol-receiver"
		receiver.semanticType = TemplateType(receiverType, model, parameters, diagnostics, parameterOwner)
		receiver.source = source
		result.children = [receiver]
		For Local parameterIndex:Int = 0 Until resolved.routine.parameters.length
			Local parameter:TSemanticParameter = resolved.routine.parameters[parameterIndex]
			If Not parameter.optional Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericEachinProtocolOperationRequiresNonDefaultArgument(resolved.routine.name))]
				Return Null
			End If
			Local parameterType:TSemanticType = parameter.semanticType
			If parameterIndex < resolved.parameterTypes.length And resolved.parameterTypes[parameterIndex] Then parameterType = resolved.parameterTypes[parameterIndex]
			Local templateParameterType:TTemplateTypeReference = TemplateType(parameterType, model, parameters, diagnostics, parameterOwner)
			Local defaultArgument:TGenericTemplateNode = TemplateDefaultValue(parameter, templateParameterType, model, parameters, diagnostics, parameterOwner)
			If Not defaultArgument Then Return Null
			result.children :+ [defaultArgument]
		Next
		If receiver.semanticType And receiver.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS And receiver.semanticType.runtimeAbiName.length > 0 Then
			result.runtimeDispatchIndex = OrdinaryClassDispatchIndex(resolved.routine, receiverType, model, diagnostics)
			If result.runtimeDispatchIndex >= 0 Then result.runtimeDispatchKind = TEMPLATE_DISPATCH_ORDINARY_CLASS
		End If
		Return result
	End Function

	' Preserve constructed bounds such as IReadable<V> for generic dispatch.
	' Only an ordinary declaring type has a fixed slot layout at template time.
	Function ConstrainedDispatchOwner:TNamedSemanticType(receiver:TSemanticType, routine:TSymbol, model:TSemanticModel)
		If Not TTypeParameterSemanticType(receiver) Then Return Null
		Local owner:TNamedSemanticType = TNamedSemanticType(TExpressionBinder.Create(model).MemberDeclaringType(receiver, routine))
		If Not owner Or Not owner.symbol Or owner.typeArguments.length Or owner.symbol.genericArity Then Return Null
		If owner.symbol.kind = SYMBOL_TYPE Or owner.symbol.kind = SYMBOL_INTERFACE Then Return owner
		Return Null
	End Function

	Function OrdinaryClassDispatchIndex:Int(routine:TSymbol, receiverType:TSemanticType, model:TSemanticModel, diagnostics:TCompilerDiagnostic[] Var)
		Local receiver:TNamedSemanticType = TNamedSemanticType(receiverType)
		If Not routine Or Not receiver Or Not receiver.symbol Or receiver.symbol.kind <> SYMBOL_TYPE Or Not receiver.symbol.memberScope Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryObjectenumeratorOperationBoundClassLayoutIdentity())]
			Return -1
		End If
		Local slots:TCompilerOrdinaryClassSlotLayoutEntry[]
		Local slotsByRoutine:TMap = New TMap
		Local visiting:TMap = New TMap
		If Not BuildOrdinaryClassSlotLayout(receiver.symbol, model, slots, slotsByRoutine, visiting, diagnostics) Then Return -1
		Local entry:TCompilerOrdinaryClassSlotLayoutEntry = TCompilerOrdinaryClassSlotLayoutEntry(slotsByRoutine.ValueForKey(routine))
		If Not entry Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryObjectenumeratorOperationStableInheritedDeclaredVirtualSlotOrdinal(routine.name))]
			Return -1
		End If
		Return entry.ordinal
	End Function

	Function OrdinaryBaseLayout:TCompilerGenericOrdinaryBase(symbol:TSymbol, model:TSemanticModel, diagnostics:String[] Var, stableAbis:TMap)
		Local structured:TCompilerDiagnostic[]
		Local result:TCompilerGenericOrdinaryBase = OrdinaryBaseLayout(symbol, model, structured, stableAbis)
		For Local diagnostic:TCompilerDiagnostic = EachIn structured
			diagnostics :+ [diagnostic.code + " " + diagnostic.message]
		Next
		Return result
	End Function

	Function OrdinaryBaseLayout:TCompilerGenericOrdinaryBase(symbol:TSymbol, model:TSemanticModel, diagnostics:TCompilerDiagnostic[] Var, stableAbis:TMap, routineAbis:TMap = Null)
		Local layout:TCompilerGenericOrdinaryBase = New TCompilerGenericOrdinaryBase
		Local baseType:TTemplateTypeReference = TemplateType(symbol.declaredType, model, Null, diagnostics)
		layout.abiName = baseType.runtimeAbiName
		If Not AppendOrdinaryBaseFields(symbol, model, layout, diagnostics, stableAbis) Then Return Null
		Local slots:TCompilerOrdinaryClassSlotLayoutEntry[]
		If Not BuildOrdinaryClassSlotLayout(symbol, model, slots, New TMap, New TMap, diagnostics) Then Return Null
		For Local slot:TCompilerOrdinaryClassSlotLayoutEntry = EachIn slots
			Local routine:TSymbol = slot.implementation
			Local ownerType:TTemplateTypeReference = TemplateType(routine.containingScope.owner.declaredType, model, Null, diagnostics)
			Local methodIr:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
			methodIr.name = routine.name
			methodIr.ordinaryOwner = ownerType.runtimeAbiName
			methodIr.ordinarySlotIndex = slot.ordinal
			methodIr.receiverType = ownerType
			methodIr.returnType = TemplateType(routine.declaredType, model, Null, diagnostics)
			Local declaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(routine.declaration)
			If routine.interfaceRecord Then
				methodIr.isTypeFunction = routine.interfaceRecord.kind = INTERFACE_RECORD_TYPE_FUNCTION
			Else
				methodIr.isTypeFunction = declaration And Not declaration.isMethod
			End If
			Local prefix:String = "m_"
			If methodIr.isTypeFunction Then prefix = "f_"
			methodIr.slotName = TCompilerAbiNamer.ClassSlotNameWithPrefix(routine, prefix)
			For Local parameter:TSemanticParameter = EachIn routine.parameters
				Local value:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
				If parameter.symbol Then value.name = parameter.symbol.name
				value.passingMode = parameter.passingMode
				value.semanticType = TemplateType(parameter.semanticType, model, Null, diagnostics)
				methodIr.parameters :+ [value]
			Next
			methodIr.signatureKey = TCompilerGenericSpecializationLowerer.MethodSignatureKey(methodIr)
			layout.methods :+ [methodIr]
		Next
		Local binder:TExpressionBinder = TExpressionBinder.Create(model)
		For Local routine:TSymbol = EachIn binder.RoutineMemberSymbols(symbol.declaredType, "New")
			If routine.genericArity Or Not routine.parameters.length Or Not routine.containingScope Then Continue
			If Not binder.ConstructorAccessible(routine, routine.containingScope.owner, symbol.memberScope) Then Continue
			Local allocationAbi:String = OrdinaryConstructorObjectNewAbiName(routine, model, symbol)
			If Not allocationAbi.length Then Continue
			Local constructor:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
			constructor.name = "New"
			constructor.visibility = routine.visibility
			constructor.returnType = TemplateType(model.BuiltinType("Void"), model, Null, diagnostics)
			constructor.ordinaryConstructorAbiName = allocationAbi[..allocationAbi.length - "_ObjectNew".length]
			constructor.ordinaryConstructorOwner = layout.abiName
			For Local sourceParameter:TSemanticParameter = EachIn routine.parameters
				Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
				If sourceParameter.symbol Then parameter.name = sourceParameter.symbol.name
				parameter.passingMode = sourceParameter.passingMode
				parameter.semanticType = TemplateType(sourceParameter.semanticType, model, Null, diagnostics)
				parameter.optional = sourceParameter.optional
				If parameter.optional And sourceParameter.defaultValue And sourceParameter.defaultValue.kind <> CONSTANT_VALUE_CALLABLE Then ..
					parameter.defaultValue = TemplateDefaultValue(sourceParameter, parameter.semanticType, model, Null, diagnostics)
				constructor.parameters :+ [parameter]
			Next
			constructor.signatureKey = TCompilerGenericSpecializationLowerer.ConstructorSignatureKey(constructor.parameters)
			layout.constructors :+ [constructor]
			If routineAbis And Not routine.isImported And constructor.ordinaryConstructorAbiName.StartsWith("bmx_generic_dependency_") Then ..
				routineAbis.Insert(routine, constructor.ordinaryConstructorAbiName)
		Next
		Return layout
	End Function

	Function AppendOrdinaryBaseFields:Int(symbol:TSymbol, model:TSemanticModel, layout:TCompilerGenericOrdinaryBase, diagnostics:TCompilerDiagnostic[] Var, stableAbis:TMap)
		If Not symbol Or Not symbol.memberScope Or symbol.genericArity Then Return False
		Local inheritance:TTypeInheritanceInfo = model.InheritanceInfo(symbol)
		If inheritance Then
			For Local edge:TInheritanceEdge = EachIn inheritance.baseEdges
				Local base:TNamedSemanticType = TNamedSemanticType(edge.semanticType)
				If Not base Or Not base.symbol Or base.symbol.name.ToLower() = "object" Then Continue
				If Not AppendOrdinaryBaseFields(base.symbol, model, layout, diagnostics, stableAbis) Then Return False
			Next
		End If
		Local ownerType:TTemplateTypeReference = TemplateType(symbol.declaredType, model, Null, diagnostics)
		If Not ownerType.runtimeAbiName.length Then Return False
		If Not symbol.isImported Then stableAbis.Insert(symbol, ownerType.runtimeAbiName)
		For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
			If member.kind <> SYMBOL_FIELD Then Continue
			Local fieldIr:TCompilerGenericFieldIr = New TCompilerGenericFieldIr
			fieldIr.name = member.name
			fieldIr.ordinaryOwner = symbol.QualifiedName()
			fieldIr.abiName = TCompilerAbiNamer.FieldName(ownerType.runtimeAbiName, member.name)
			fieldIr.semanticType = TemplateType(member.declaredType, model, Null, diagnostics)
			layout.fields :+ [fieldIr]
		Next
		Return True
	End Function

	Function OrdinaryInterfaceDispatchIndex:Int(routine:TSymbol, receiverType:TSemanticType, model:TSemanticModel, diagnostics:TCompilerDiagnostic[] Var)
		Local receiver:TNamedSemanticType = TNamedSemanticType(receiverType)
		If Not routine Or Not receiver Or Not receiver.symbol Or receiver.symbol.kind <> SYMBOL_INTERFACE Or Not receiver.symbol.memberScope Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceOperationBoundInterfaceLayoutIdentity())]
			Return -1
		End If
		Local slots:TCompilerOrdinaryClassSlotLayoutEntry[]
		Local slotsByRoutine:TMap = New TMap
		Local visiting:TMap = New TMap
		If Not BuildOrdinaryInterfaceSlotLayout(receiver.symbol, model, slots, slotsByRoutine, visiting, diagnostics) Then Return -1
		Local entry:TCompilerOrdinaryClassSlotLayoutEntry = TCompilerOrdinaryClassSlotLayoutEntry(slotsByRoutine.ValueForKey(routine))
		If Not entry Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceOperationStableInheritedDeclaredSlotOrdinal(routine.name))]
			Return -1
		End If
		Return entry.ordinal
	End Function

	Function BuildOrdinaryInterfaceSlotLayout:Int(symbol:TSymbol, model:TSemanticModel, slots:TCompilerOrdinaryClassSlotLayoutEntry[] Var, slotsByRoutine:TMap, visiting:TMap, diagnostics:TCompilerDiagnostic[] Var)
		If Not symbol Or Not symbol.memberScope Or Not model Then Return False
		If visiting.Contains(symbol) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceRecursiveLayout(symbol.QualifiedName()))]
			Return False
		End If
		visiting.Insert(symbol, symbol)
		Local inheritance:TTypeInheritanceInfo = model.InheritanceInfo(symbol)
		If inheritance Then
			Local edges:TInheritanceEdge[] = inheritance.baseEdges + inheritance.interfaceEdges
			For Local edge:TInheritanceEdge = EachIn edges
				Local parent:TNamedSemanticType = TNamedSemanticType(edge.semanticType)
				If Not parent Or Not parent.symbol Or parent.symbol.kind <> SYMBOL_INTERFACE Then Continue
				If Not BuildOrdinaryInterfaceSlotLayout(parent.symbol, model, slots, slotsByRoutine, visiting, diagnostics) Then
					visiting.Remove(symbol)
					Return False
				End If
			Next
		End If
		For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
			If Not member Or member.kind <> SYMBOL_ROUTINE Or member.genericArity Then Continue
			If slotsByRoutine.Contains(member) Then Continue
			Local entry:TCompilerOrdinaryClassSlotLayoutEntry = New TCompilerOrdinaryClassSlotLayoutEntry
			entry.ordinal = slots.length
			entry.implementation = member
			slots :+ [entry]
			slotsByRoutine.Insert(member, entry)
		Next
		visiting.Remove(symbol)
		Return True
	End Function

	Function BuildOrdinaryClassSlotLayout:Int(symbol:TSymbol, model:TSemanticModel, slots:TCompilerOrdinaryClassSlotLayoutEntry[] Var, slotsByRoutine:TMap, visiting:TMap, diagnostics:TCompilerDiagnostic[] Var)
		If Not symbol Or Not symbol.memberScope Or Not model Then Return False
		If visiting.Contains(symbol) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryObjectenumeratorReceiverRecursiveClassLayout(symbol.QualifiedName()))]
			Return False
		End If
		visiting.Insert(symbol, symbol)
		Local baseSymbol:TSymbol
		Local inheritance:TTypeInheritanceInfo = model.InheritanceInfo(symbol)
		If inheritance Then
			For Local edge:TInheritanceEdge = EachIn inheritance.baseEdges
				Local baseType:TNamedSemanticType = TNamedSemanticType(edge.semanticType)
				If baseType And baseType.symbol And baseType.symbol.kind = SYMBOL_TYPE Then
					baseSymbol = baseType.symbol
					Exit
				End If
			Next
		End If
		If baseSymbol And baseSymbol.name.ToLower() <> "object" Then
			If Not BuildOrdinaryClassSlotLayout(baseSymbol, model, slots, slotsByRoutine, visiting, diagnostics) Then
				visiting.Remove(symbol)
				Return False
			End If
		End If
		For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
			If Not OrdinaryClassSlotMember(member) Then Continue
			Local entry:TCompilerOrdinaryClassSlotLayoutEntry
			Local memberDeclaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(member.declaration)
			Local isMethod:Int = (memberDeclaration And memberDeclaration.isMethod) Or (member.interfaceRecord And member.interfaceRecord.kind = INTERFACE_RECORD_METHOD)
			If isMethod And baseSymbol Then
				Local validator:TInheritanceValidator = New TInheritanceValidator
				validator.model = model
				Local overridden:TSymbol = validator.OverriddenRoutine(member, baseSymbol.declaredType, 0)
				If overridden Then entry = TCompilerOrdinaryClassSlotLayoutEntry(slotsByRoutine.ValueForKey(overridden))
			End If
			If entry Then
				entry.implementation = member
				slots[entry.ordinal] = entry
			Else
				entry = New TCompilerOrdinaryClassSlotLayoutEntry
				entry.ordinal = slots.length
				entry.implementation = member
				slots :+ [entry]
			End If
			slotsByRoutine.Insert(member, entry)
		Next
		visiting.Remove(symbol)
		Return True
	End Function

	Function OrdinaryClassSlotMember:Int(symbol:TSymbol)
		If Not symbol Or symbol.kind <> SYMBOL_ROUTINE Or symbol.genericArity <> 0 Then Return False
		Local name:String = symbol.name.ToLower()
		If name = "new" Or name = "delete" Then Return False
		If OrdinaryObjectSlotKind(symbol) Then Return False
		Return True
	End Function

	Function OrdinaryObjectSlotKind:Int(symbol:TSymbol)
		If Not symbol Then Return False
		For Local parameter:TSemanticParameter = EachIn symbol.parameters
			If parameter.passingMode <> PARAMETER_PASS_VALUE Then Return False
		Next
		Local returnType:TBuiltinSemanticType = TBuiltinSemanticType(symbol.declaredType)
		Local returnName:String
		If returnType Then returnName = returnType.name.ToLower()
		Select symbol.name.ToLower()
			Case "tostring"
				Return symbol.parameters.length = 0 And returnName = "string"
			Case "compare"
				Return symbol.parameters.length = 1 And returnName = "int" And IsBuiltinSemanticType(symbol.parameters[0].semanticType, "object")
			Case "sendmessage"
				Return symbol.parameters.length = 2 And returnName = "object" And IsBuiltinSemanticType(symbol.parameters[0].semanticType, "object") And IsBuiltinSemanticType(symbol.parameters[1].semanticType, "object")
			Case "hashcode"
				Return symbol.parameters.length = 0 And returnName = "uint"
			Case "equals"
				Return symbol.parameters.length = 1 And returnName = "int" And IsBuiltinSemanticType(symbol.parameters[0].semanticType, "object")
		End Select
		Return False
	End Function

	Function IsBuiltinSemanticType:Int(value:TSemanticType, name:String)
		Local builtin:TBuiltinSemanticType = TBuiltinSemanticType(value)
		Return builtin And builtin.name.ToLower() = name
	End Function

	Function TemplateLoopLabel:String(syntax:TSyntaxNode)
		Local label:TLabelSyntax
		Local whileStatement:TWhileStatementSyntax = TWhileStatementSyntax(syntax)
		If whileStatement Then label = whileStatement.label
		Local repeatStatement:TRepeatStatementSyntax = TRepeatStatementSyntax(syntax)
		If repeatStatement Then label = repeatStatement.label
		Local forStatement:TForStatementSyntax = TForStatementSyntax(syntax)
		If forStatement Then label = forStatement.label
		If label And label.nameToken Then Return label.nameToken.text.ToLower()
		Return ""
	End Function

	Function TemplateBlock:TGenericTemplateNode(block:TBoundBlockStatement, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int = TEMPLATE_PARAMETER_OWNER_TYPE, context:TCompilerGenericTemplateBodyContext = Null)
		If Not block Then Return Null
		If Not context Then context = New TCompilerGenericTemplateBodyContext
		If Not context.localRoutineContext Then context.localRoutineContext = New TCompilerGenericLocalRoutineContext
		Local result:TGenericTemplateNode = New TGenericTemplateNode
		result.kind = TEMPLATE_NODE_BLOCK
		result.source = SourceLocation(block.syntax, model)
		For Local statement:TBoundStatement = EachIn block.statements
			Local templateStatement:TGenericTemplateNode = TemplateStatement(statement, model, parameters, diagnostics, parameterOwner, context)
			If templateStatement Then result.children :+ [templateStatement]
		Next
		Return result
	End Function

	Function TemplateMemberInitializer:TGenericTemplateNode(declarator:TVariableDeclaratorSyntax, member:TGenericTemplateMember, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var)
		If Not declarator Then Return Null
		If declarator.initializer Then Return TemplateExpression(model.BoundExpression(declarator.initializer), model, parameters, diagnostics)
		If Not declarator.arrayDimensions.length Then Return Null

		Local dimensions:TBoundExpression[] = New TBoundExpression[declarator.arrayDimensions.length]
		For Local index:Int = 0 Until dimensions.length
			dimensions[index] = model.BoundExpression(declarator.arrayDimensions[index])
		Next
		Return TemplateArrayAllocation(member.semanticType, dimensions, member.source, model, parameters, diagnostics)
	End Function

	Function TemplateArrayAllocation:TGenericTemplateNode(semanticType:TTemplateTypeReference, dimensions:TBoundExpression[], source:TTemplateSourceLocation, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int = TEMPLATE_PARAMETER_OWNER_TYPE, localRoutineContext:TCompilerGenericLocalRoutineContext = Null)
		If Not semanticType Or semanticType.kind <> TEMPLATE_TYPE_ARRAY Or dimensions.length <> semanticType.rank Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericManagedArrayAllocationRequiresDimensionPerDeclaredRank())]
			Return Null
		End If
		Local allocation:TGenericTemplateNode = New TGenericTemplateNode
		allocation.kind = TEMPLATE_NODE_NEW
		allocation.semanticType = semanticType
		allocation.source = source
		For Local dimensionExpression:TBoundExpression = EachIn dimensions
			Local dimension:TGenericTemplateNode = TemplateExpression(dimensionExpression, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			If Not dimension Then Return Null
			allocation.children :+ [dimension]
		Next
		Return allocation
	End Function

	Function RoutineGlobalIdentity:String(symbol:TSymbol)
		If Not symbol Or symbol.kind <> SYMBOL_GLOBAL Or symbol.isExternal Then Return ""
		Local scopePath:String
		Local insideRoutine:Int
		Local scope:TScope = symbol.containingScope
		While scope
			If scope.kind = SCOPE_ROUTINE Then insideRoutine = True
			If scope.parent Then
				' The scope path distinguishes sibling blocks and overloaded routines
				' without making the storage identity depend on source paths or lines.
				For Local index:Int = 0 Until scope.parent.children.length
					If scope.parent.children[index] <> scope Then Continue
					scopePath = "_" + index + scopePath
					Exit
				Next
			End If
			scope = scope.parent
		Wend
		If insideRoutine Then
			For Local index:Int = 0 Until symbol.containingScope.declaredSymbols.length
				If symbol.containingScope.declaredSymbols[index] = symbol Then
					Return "routine-global:" + scopePath[1..] + "_" + index + "_" + TCompilerAbiNamer.Sanitize(symbol.normalizedName)
				End If
			Next
		End If
		Return ""
	End Function

	Function TemplateLocalDeclaration:TGenericTemplateNode(variable:TBoundVariable, statement:TBoundStatement, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int, context:TCompilerGenericTemplateBodyContext)
		Local globalIdentity:String
		If variable Then globalIdentity = RoutineGlobalIdentity(variable.symbol)
		Local syntax:TVariableDeclarationStatementSyntax = TVariableDeclarationStatementSyntax(statement.syntax)
		If globalIdentity.length And syntax And syntax.declarationToken.text.ToLower() = "threadedglobal" Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericThreadedGlobalInRoutineUnsupported())]
			Return Null
		End If
		If Not variable Or Not variable.symbol Or (variable.symbol.kind <> SYMBOL_LOCAL And variable.symbol.kind <> SYMBOL_CONST And Not globalIdentity.length) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericSequentialBodyDeclarationKindUnsupported())]
			Return Null
		End If
		Local result:TGenericTemplateNode = New TGenericTemplateNode
		result.kind = TEMPLATE_NODE_DECLARATION
		result.valueText = variable.symbol.name
		result.identity = globalIdentity
		If Not globalIdentity.length And (variable.symbol.isReadOnly Or variable.symbol.kind = SYMBOL_CONST) Then result.identity = "readonly"
		result.semanticType = TemplateType(variable.symbol.declaredType, model, parameters, diagnostics, parameterOwner)
		result.source = SourceLocation(statement.syntax, model)
		If variable.initializer Then
			Local initializer:TGenericTemplateNode = TemplateExpression(variable.initializer, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			If initializer Then result.children = [initializer]
		Else If variable.arrayDimensions.length Then
			Local allocation:TGenericTemplateNode = TemplateArrayAllocation(result.semanticType, variable.arrayDimensions, result.source, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			If Not allocation Then Return Null
			result.children = [allocation]
		End If
		Return result
	End Function

	Function SupportedLoopTarget:Int(expression:TBoundExpression)
		Local symbolExpression:TBoundSymbolExpression = TBoundSymbolExpression(expression)
		If symbolExpression And symbolExpression.symbol Then
			Select symbolExpression.symbol.kind
				Case SYMBOL_LOCAL, SYMBOL_PARAMETER, SYMBOL_FIELD, SYMBOL_GLOBAL
					Return True
			End Select
		End If
		Local memberExpression:TBoundMemberExpression = TBoundMemberExpression(expression)
		If memberExpression And memberExpression.access And memberExpression.access.member Then
			Return memberExpression.access.member.kind = SYMBOL_FIELD Or memberExpression.access.member.kind = SYMBOL_GLOBAL
		End If
		Local indexExpression:TBoundIndexExpression = TBoundIndexExpression(expression)
		If indexExpression And indexExpression.access And indexExpression.access.accessKind = INDEX_ACCESS_ARRAY And indexExpression.indexes.length = 1 Then Return True
		Return False
	End Function

	Function CloseableInterfaceType:TNamedSemanticType(value:TSemanticType, model:TSemanticModel, depth:Int = 0)
		If depth > 64 Or Not value Or Not model Then Return Null
		Local named:TNamedSemanticType = TNamedSemanticType(value)
		If Not named Or Not named.symbol Then Return Null
		If named.symbol.kind = SYMBOL_INTERFACE And named.symbol.name.ToLower() = "icloseable" Then Return named
		Local inheritance:TTypeInheritanceInfo = model.InheritanceInfo(named.symbol)
		If Not inheritance Then Return Null
		Local substitutions:TMap = TCompilerGenericInheritance.TypeSubstitutions(named)
		For Local edge:TInheritanceEdge = EachIn inheritance.baseEdges + inheritance.interfaceEdges
			If Not edge Then Continue
			Local inheritedType:TSemanticType = TGenericRoutineInference.Substitute(edge.semanticType, substitutions)
			Local found:TNamedSemanticType = CloseableInterfaceType(inheritedType, model, depth + 1)
			If found Then Return found
		Next
		Return Null
	End Function

	Function TemplateUsingCloseCall:TGenericTemplateNode(variable:TBoundVariable, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int, context:TCompilerGenericTemplateBodyContext)
		If Not variable Or Not variable.symbol Then Return Null
		Local closeable:TNamedSemanticType = CloseableInterfaceType(variable.symbol.declaredType, model)
		If Not closeable Or Not closeable.symbol Or Not closeable.symbol.memberScope Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3073", TBccMessages.GenericUsingResourceNotExposeIcloseableInterfaceContract(variable.symbol.name))]
			Return Null
		End If
		Local closeRoutine:TSymbol
		For Local candidate:TSymbol = EachIn closeable.symbol.memberScope.LookupLocal("close")
			If candidate And candidate.kind = SYMBOL_ROUTINE And Not candidate.parameters.length Then closeRoutine = candidate; Exit
		Next
		Local interfaceCloseRoutine:TSymbol = closeRoutine
		Local resourceType:TNamedSemanticType = TNamedSemanticType(variable.symbol.declaredType)
		If resourceType And resourceType.symbol And resourceType.symbol.memberScope Then
			For Local candidate:TSymbol = EachIn resourceType.symbol.memberScope.LookupLocal("close")
				If candidate And candidate.kind = SYMBOL_ROUTINE And Not candidate.parameters.length Then closeRoutine = candidate; Exit
			Next
		End If
		If Not closeRoutine Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3073", TBccMessages.GenericUsingIcloseableContractParameterlessCloseMethod())]
			Return Null
		End If
		Local receiver:TBoundSymbolExpression = New TBoundSymbolExpression
		receiver.boundKind = BOUND_EXPRESSION_SYMBOL
		receiver.semanticType = variable.symbol.declaredType
		receiver.symbol = variable.symbol
		If resourceType And resourceType.symbol Then
			Local interfaceType:TTemplateTypeReference = TemplateType(closeable, model, parameters, diagnostics, parameterOwner)
			If Not interfaceType Or interfaceType.runtimeKind <> TEMPLATE_RUNTIME_INTERFACE Or Not interfaceType.runtimeAbiName.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3073", TBccMessages.GenericUsingIcloseableContractPublishedOrdinaryInterfaceAbi())]
				Return Null
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_CALL
			result.identity = "ordinary-interface-call"
			result.valueText = "Close"
			result.semanticType = TemplateType(closeRoutine.declaredType, model, parameters, diagnostics, parameterOwner)
			result.referencedSymbol = SymbolReference(interfaceCloseRoutine, model)
			result.referencedSymbol.overloadKey = interfaceType.runtimeAbiName
			result.runtimeDispatchIndex = OrdinaryInterfaceDispatchIndex(interfaceCloseRoutine, closeable, model, diagnostics)
			If result.runtimeDispatchIndex >= 0 Then result.runtimeDispatchKind = TEMPLATE_DISPATCH_ORDINARY_CLASS
			Local receiverNode:TGenericTemplateNode = TemplateExpression(receiver, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			If receiverNode Then result.children = [receiverNode]
			Return result
		End If
		Local resolved:TResolvedCall = New TResolvedCall
		resolved.routine = closeRoutine
		resolved.returnType = closeRoutine.declaredType
		resolved.parameterTypes = New TSemanticType[0]
		Local call:TBoundCallExpression = New TBoundCallExpression
		call.boundKind = BOUND_EXPRESSION_CALL
		call.semanticType = resolved.returnType
		call.isSynthetic = True
		call.resolvedCall = resolved
		call.receiver = receiver
		Return TemplateExpression(call, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
	End Function

	Function TemplateStatement:TGenericTemplateNode(statement:TBoundStatement, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int = TEMPLATE_PARAMETER_OWNER_TYPE, context:TCompilerGenericTemplateBodyContext = Null)
		If Not context Then context = New TCompilerGenericTemplateBodyContext
		Local variables:TBoundVariableDeclarationStatement = TBoundVariableDeclarationStatement(statement)
		If variables Then
			If Not variables.variables.length Then Return Null
			Local declarations:TGenericTemplateNode = New TGenericTemplateNode
			declarations.kind = TEMPLATE_NODE_BLOCK
			declarations.valueText = "local-declarations"
			declarations.source = SourceLocation(statement.syntax, model)
			For Local variable:TBoundVariable = EachIn variables.variables
				Local declaration:TGenericTemplateNode = TemplateLocalDeclaration(variable, statement, model, parameters, diagnostics, parameterOwner, context)
				If declaration Then declarations.children :+ [declaration]
			Next
			If declarations.children.length = 1 Then Return declarations.children[0]
			Return declarations
		End If
		Local conditional:TBoundIfStatement = TBoundIfStatement(statement)
		If conditional Then
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_BRANCH
			result.valueText = "if"
			result.semanticType = TemplateType(conditional.condition.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(statement.syntax, model)
			Local condition:TGenericTemplateNode = TemplateExpression(conditional.condition, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			Local thenBody:TGenericTemplateNode = TemplateBlock(conditional.thenBody, model, parameters, diagnostics, parameterOwner, context)
			If condition And thenBody Then result.children = [condition, thenBody]
			For Local clause:TBoundConditionalClause = EachIn conditional.elseIfClauses
				If Not clause Then Continue
				Local clauseCondition:TGenericTemplateNode = TemplateExpression(clause.condition, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
				Local clauseBody:TGenericTemplateNode = TemplateBlock(clause.body, model, parameters, diagnostics, parameterOwner, context)
				If clauseCondition And clauseBody Then result.children :+ [clauseCondition, clauseBody]
			Next
			If conditional.elseBody Then
				Local elseBody:TGenericTemplateNode = TemplateBlock(conditional.elseBody, model, parameters, diagnostics, parameterOwner, context)
				If elseBody Then result.children :+ [elseBody]
			End If
			Return result
		End If
		Local whileStatement:TBoundWhileStatement = TBoundWhileStatement(statement)
		If whileStatement Then
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_LOOP
			result.valueText = "while"
			Local loop:TCompilerGenericTemplateLoopContext = context.BeginLoop(TemplateLoopLabel(statement.syntax))
			result.identity = loop.identity
			result.semanticType = TemplateType(whileStatement.condition.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(statement.syntax, model)
			Local condition:TGenericTemplateNode = TemplateExpression(whileStatement.condition, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			Local body:TGenericTemplateNode = TemplateBlock(whileStatement.body, model, parameters, diagnostics, parameterOwner, context)
			context.EndLoop(loop)
			If condition And body Then result.children = [condition, body]
			Return result
		End If
		Local repeatStatement:TBoundRepeatStatement = TBoundRepeatStatement(statement)
		If repeatStatement Then
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_LOOP
			result.valueText = "repeat-until"
			If repeatStatement.isForever Then result.valueText = "repeat-forever"
			Local loop:TCompilerGenericTemplateLoopContext = context.BeginLoop(TemplateLoopLabel(statement.syntax))
			result.identity = loop.identity
			result.source = SourceLocation(statement.syntax, model)
			Local body:TGenericTemplateNode = TemplateBlock(repeatStatement.body, model, parameters, diagnostics, parameterOwner, context)
			context.EndLoop(loop)
			If body Then result.children = [body]
			If Not repeatStatement.isForever Then
				result.semanticType = TemplateType(repeatStatement.condition.semanticType, model, parameters, diagnostics, parameterOwner)
				Local condition:TGenericTemplateNode = TemplateExpression(repeatStatement.condition, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
				If condition Then result.children :+ [condition]
			End If
			Return result
		End If
		Local forStatement:TBoundForStatement = TBoundForStatement(statement)
		If forStatement Then
			If forStatement.isEachIn Then
				If Not forStatement.iteration Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3054", TBccMessages.GenericEachinResolvedIterationProtocol())]
					Return Null
				End If
				If forStatement.iteration.protocolKind <> EACH_IN_PROTOCOL_STRING And forStatement.iteration.protocolKind <> EACH_IN_PROTOCOL_ARRAY And forStatement.iteration.protocolKind <> EACH_IN_PROTOCOL_STATIC_ARRAY And forStatement.iteration.protocolKind <> EACH_IN_PROTOCOL_ITERABLE And forStatement.iteration.protocolKind <> EACH_IN_PROTOCOL_ITERATOR And forStatement.iteration.protocolKind <> EACH_IN_PROTOCOL_OBJECT_ENUMERATOR Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3054", TBccMessages.GenericEachinProtocolUnsupported(forStatement.iteration.protocolKind))]
					Return Null
				End If
				If Not forStatement.loopVariable And Not SupportedLoopTarget(forStatement.target) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3054", TBccMessages.GenericEachinTargetBeDeclaredLoopLocalAssignableLocalVar())]
					Return Null
				End If
				If (forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_ITERABLE Or forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_ITERATOR Or forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_OBJECT_ENUMERATOR) And (Not forStatement.iteration.advance Or Not forStatement.iteration.current Or ((forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_ITERABLE Or forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_OBJECT_ENUMERATOR) And Not forStatement.iteration.iteratorFactory)) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericEachinIncompleteBoundProtocolOperations())]
					Return Null
				End If
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_LOOP
				Select forStatement.iteration.protocolKind
					Case EACH_IN_PROTOCOL_STRING
						result.valueText = "eachin-string"
					Case EACH_IN_PROTOCOL_ARRAY
						result.valueText = "eachin-array"
					Case EACH_IN_PROTOCOL_STATIC_ARRAY
						result.valueText = "eachin-static-array"
					Case EACH_IN_PROTOCOL_ITERABLE
						result.valueText = "eachin-iterable"
					Case EACH_IN_PROTOCOL_ITERATOR
						result.valueText = "eachin-iterator"
					Case EACH_IN_PROTOCOL_OBJECT_ENUMERATOR
						result.valueText = "eachin-object-enumerator"
				End Select
				Local loop:TCompilerGenericTemplateLoopContext = context.BeginLoop(TemplateLoopLabel(statement.syntax))
				result.identity = loop.identity
				result.source = SourceLocation(statement.syntax, model)
				Local target:TGenericTemplateNode
				If forStatement.loopVariable Then
					target = New TGenericTemplateNode
					target.kind = TEMPLATE_NODE_DECLARATION
					target.valueText = forStatement.loopVariable.name
					target.semanticType = TemplateType(forStatement.loopVariable.declaredType, model, parameters, diagnostics, parameterOwner)
					target.source = result.source
				Else
					target = TemplateExpression(forStatement.target, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
				End If
				Local collection:TGenericTemplateNode = TemplateExpression(forStatement.collection, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
				If forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_ITERABLE Or forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_ITERATOR Or forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_OBJECT_ENUMERATOR Then
					Local iteratorType:TGenericTemplateNode = New TGenericTemplateNode
					iteratorType.kind = TEMPLATE_NODE_DECLARATION
					iteratorType.valueText = "iterator"
					iteratorType.semanticType = TemplateType(forStatement.iteration.iteratorType, model, parameters, diagnostics, parameterOwner)
					iteratorType.source = result.source
					Local factory:TGenericTemplateNode = New TGenericTemplateNode
					factory.kind = TEMPLATE_NODE_LITERAL
					factory.valueText = "direct"
					factory.source = result.source
					If forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_ITERABLE Or forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_OBJECT_ENUMERATOR Then factory = TemplateEachInOperation(forStatement.iteration.iteratorFactory, forStatement.collection.semanticType, model, parameters, diagnostics, parameterOwner, result.source)
					Local advance:TGenericTemplateNode = TemplateEachInOperation(forStatement.iteration.advance, forStatement.iteration.iteratorType, model, parameters, diagnostics, parameterOwner, result.source)
					Local current:TGenericTemplateNode = TemplateEachInOperation(forStatement.iteration.current, forStatement.iteration.iteratorType, model, parameters, diagnostics, parameterOwner, result.source)
					Local cleanupStep:TGenericTemplateNode = New TGenericTemplateNode
					cleanupStep.kind = TEMPLATE_NODE_BLOCK
					cleanupStep.valueText = "cleanup-iterator"
					cleanupStep.identity = loop.identity
					cleanupStep.source = result.source
					context.PushCleanup(cleanupStep)
					loop.continueCleanupDepth = context.activeCleanupSteps.length
					Local body:TGenericTemplateNode = TemplateBlock(forStatement.body, model, parameters, diagnostics, parameterOwner, context)
					context.PopCleanup()
					context.EndLoop(loop)
					If forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_OBJECT_ENUMERATOR Then
						Local adaptation:TGenericTemplateNode = New TGenericTemplateNode
						adaptation.kind = TEMPLATE_NODE_CONVERSION
						adaptation.identity = "legacy-object-adaptation"
						adaptation.valueText = "object-checked-cast"
						If target Then adaptation.semanticType = target.semanticType
						adaptation.source = result.source
						If target And target.semanticType And target.semanticType.kind = TEMPLATE_TYPE_BUILTIN And target.semanticType.symbolName.ToLower() = "object" Then adaptation.valueText = "object-direct"
						If target And target.semanticType And target.semanticType.kind = TEMPLATE_TYPE_BUILTIN And target.semanticType.symbolName.ToLower() = "string" Then adaptation.valueText = "object-string"
						If target And collection And iteratorType And factory And advance And current And adaptation And body Then result.children = [target, collection, iteratorType, factory, advance, current, adaptation, body]
						Return result
					End If
					If target And collection And iteratorType And factory And advance And current And body Then result.children = [target, collection, iteratorType, factory, advance, current, body]
					Return result
				End If
				Local body:TGenericTemplateNode = TemplateBlock(forStatement.body, model, parameters, diagnostics, parameterOwner, context)
				context.EndLoop(loop)
				If target And collection And body Then result.children = [target, collection, body]
				Return result
			End If
			If Not forStatement.loopVariable And Not SupportedLoopTarget(forStatement.target) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3052", TBccMessages.GenericRangeTargetBeDeclaredLoopLocalAssignableLocalVar())]
				Return Null
			End If
			Local syntax:TForStatementSyntax = TForStatementSyntax(statement.syntax)
			If Not syntax Or Not syntax.header Or Not syntax.header.rangeToken Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3052", TBccMessages.GenericRangeBoundUntilIdentity())]
				Return Null
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_LOOP
			result.valueText = "for-" + syntax.header.rangeToken.text.ToLower()
			Local unaryStep:TBoundUnaryExpression = TBoundUnaryExpression(forStatement.stepExpression)
			If unaryStep And unaryStep.operatorText = "-" Then result.valueText = result.valueText + "-down"
			Local loop:TCompilerGenericTemplateLoopContext = context.BeginLoop(TemplateLoopLabel(statement.syntax))
			result.identity = loop.identity
			result.source = SourceLocation(statement.syntax, model)
			Local target:TGenericTemplateNode
			If forStatement.loopVariable Then
				target = New TGenericTemplateNode
				target.kind = TEMPLATE_NODE_DECLARATION
				target.valueText = forStatement.loopVariable.name
				target.semanticType = TemplateType(forStatement.loopVariable.declaredType, model, parameters, diagnostics, parameterOwner)
				target.source = result.source
			Else
				target = TemplateExpression(forStatement.target, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			End If
			Local initialValue:TGenericTemplateNode = TemplateExpression(forStatement.initialValue, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			Local limitValue:TGenericTemplateNode = TemplateExpression(forStatement.limit, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			Local stepValue:TGenericTemplateNode
			If forStatement.stepExpression Then
				stepValue = TemplateExpression(forStatement.stepExpression, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			Else
				stepValue = New TGenericTemplateNode
				stepValue.kind = TEMPLATE_NODE_LITERAL
				stepValue.valueText = "1"
				If target Then stepValue.semanticType = target.semanticType
				stepValue.source = result.source
			End If
			Local body:TGenericTemplateNode = TemplateBlock(forStatement.body, model, parameters, diagnostics, parameterOwner, context)
			context.EndLoop(loop)
			If target And initialValue And limitValue And stepValue And body Then result.children = [target, initialValue, limitValue, stepValue, body]
			Return result
		End If
		Local selected:TBoundSelectStatement = TBoundSelectStatement(statement)
		If selected Then
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_SELECT
			result.identity = context.NewSelectIdentity()
			result.semanticType = TemplateType(selected.expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(statement.syntax, model)
			Local selector:TGenericTemplateNode = TemplateExpression(selected.expression, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			If selector Then result.children = [selector]
			For Local selectedCase:TBoundSelectCase = EachIn selected.cases
				If Not selectedCase Then Continue
				Local caseNode:TGenericTemplateNode = New TGenericTemplateNode
				caseNode.kind = TEMPLATE_NODE_BLOCK
				caseNode.valueText = "select-case"
				caseNode.source = SourceLocation(selectedCase.syntax, model)
				For Local caseValue:TBoundExpression = EachIn selectedCase.values
					Local valueNode:TGenericTemplateNode = TemplateExpression(caseValue, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
					If valueNode Then caseNode.children :+ [valueNode]
				Next
				Local caseBody:TGenericTemplateNode = TemplateBlock(selectedCase.body, model, parameters, diagnostics, parameterOwner, context)
				If caseBody Then caseNode.children :+ [caseBody]
				result.children :+ [caseNode]
			Next
			If selected.defaultBody Then
				Local defaultNode:TGenericTemplateNode = New TGenericTemplateNode
				defaultNode.kind = TEMPLATE_NODE_BLOCK
				defaultNode.valueText = "select-default"
				defaultNode.source = result.source
				Local defaultBody:TGenericTemplateNode = TemplateBlock(selected.defaultBody, model, parameters, diagnostics, parameterOwner, context)
				If defaultBody Then defaultNode.children = [defaultBody]
				result.children :+ [defaultNode]
			End If
			Return result
		End If
		Local guarded:TBoundTryStatement = TBoundTryStatement(statement)
		If guarded Then
			If Not guarded.catches.length And Not guarded.finallyBody Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3072", TBccMessages.GenericTryRequiresCatchFinallyRouting())]
				Return Null
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_TRY
			If guarded.catches.length And guarded.finallyBody Then
				result.valueText = "catch-finally"
			Else If guarded.catches.length Then
				result.valueText = "catch"
			Else
				result.valueText = "finally"
			End If
			result.source = SourceLocation(statement.syntax, model)
			result.identity = "try" + result.source.start
			' Build the Finally body outside its own cleanup edge: a transfer
			' originating in Finally runs only enclosing cleanups.
			Local finallyBody:TGenericTemplateNode
			If guarded.finallyBody Then
				finallyBody = TemplateBlock(guarded.finallyBody, model, parameters, diagnostics, parameterOwner, context)
				Local cleanupStep:TGenericTemplateNode = New TGenericTemplateNode
				cleanupStep.kind = TEMPLATE_NODE_BLOCK
				cleanupStep.valueText = "cleanup-finally"
				cleanupStep.identity = result.identity
				cleanupStep.source = result.source
				If finallyBody Then cleanupStep.children = [finallyBody]
				context.PushCleanup(cleanupStep)
			End If
			If guarded.catches.length Then
				Local catchFrameCleanup:TGenericTemplateNode = New TGenericTemplateNode
				catchFrameCleanup.kind = TEMPLATE_NODE_BLOCK
				catchFrameCleanup.valueText = "cleanup-try"
				catchFrameCleanup.identity = result.identity
				catchFrameCleanup.source = result.source
				context.PushCleanup(catchFrameCleanup)
			End If
			context.activeYieldExceptionFrameDepth :+ (guarded.catches.length > 0) + (guarded.finallyBody <> Null)
			Local body:TGenericTemplateNode = TemplateBlock(guarded.body, model, parameters, diagnostics, parameterOwner, context)
			context.activeYieldExceptionFrameDepth :- (guarded.catches.length > 0) + (guarded.finallyBody <> Null)
			If guarded.catches.length Then context.PopCleanup()
			If body Then result.children = [body]
			For Local guardedCatch:TBoundCatchClause = EachIn guarded.catches
				If Not guardedCatch Or Not guardedCatch.parameter Then Continue
				Local catchNode:TGenericTemplateNode = New TGenericTemplateNode
				catchNode.kind = TEMPLATE_NODE_BLOCK
				catchNode.valueText = "catch-clause"
				catchNode.source = SourceLocation(guardedCatch.syntax, model)
				Local parameterNode:TGenericTemplateNode = New TGenericTemplateNode
				parameterNode.kind = TEMPLATE_NODE_DECLARATION
				parameterNode.identity = "catch-parameter"
				parameterNode.valueText = guardedCatch.parameter.name
				parameterNode.semanticType = TemplateType(guardedCatch.parameter.declaredType, model, parameters, diagnostics, parameterOwner)
				parameterNode.source = catchNode.source
				If guarded.finallyBody Then context.activeYieldExceptionFrameDepth :+ 1
				Local catchBody:TGenericTemplateNode = TemplateBlock(guardedCatch.body, model, parameters, diagnostics, parameterOwner, context)
				If guarded.finallyBody Then context.activeYieldExceptionFrameDepth :- 1
				If parameterNode.semanticType And catchBody Then catchNode.children = [parameterNode, catchBody]
				result.children :+ [catchNode]
			Next
			If guarded.finallyBody Then
				context.PopCleanup()
				If finallyBody Then
					Local finallyNode:TGenericTemplateNode = New TGenericTemplateNode
					finallyNode.kind = TEMPLATE_NODE_BLOCK
					finallyNode.valueText = "finally-body"
					finallyNode.source = result.source
					finallyNode.children = [finallyBody]
					result.children :+ [finallyNode]
				End If
			End If
			Return result
		End If
		Local usingStatement:TBoundUsingStatement = TBoundUsingStatement(statement)
		If usingStatement Then
			If Not usingStatement.resources.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3073", TBccMessages.GenericUsingRequiresLeastBoundResource())]
				Return Null
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_USING
			result.identity = "using" + SourceLocation(statement.syntax, model).start
			result.source = SourceLocation(statement.syntax, model)
			Local cleanupStep:TGenericTemplateNode = New TGenericTemplateNode
			cleanupStep.kind = TEMPLATE_NODE_BLOCK
			cleanupStep.valueText = "cleanup-using"
			cleanupStep.identity = result.identity
			cleanupStep.source = result.source
			For Local boundResource:TBoundVariableDeclarationStatement = EachIn usingStatement.resources
				If Not boundResource Or boundResource.variables.length <> 1 Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3073", TBccMessages.GenericUsingRequiresResourcePerDeclaration())]
					Return Null
				End If
				Local variable:TBoundVariable = boundResource.variables[0]
				Local declaration:TGenericTemplateNode = TemplateLocalDeclaration(variable, boundResource, model, parameters, diagnostics, parameterOwner, context)
				Local closeCall:TGenericTemplateNode = TemplateUsingCloseCall(variable, model, parameters, diagnostics, parameterOwner, context)
				If Not declaration Or Not closeCall Then Return Null
				Local resource:TGenericTemplateNode = New TGenericTemplateNode
				resource.kind = TEMPLATE_NODE_BLOCK
				resource.valueText = "using-resource"
				resource.source = SourceLocation(boundResource.syntax, model)
				resource.children = [declaration, closeCall]
				result.children :+ [resource]
				cleanupStep.children :+ [resource]
			Next
			context.PushCleanup(cleanupStep)
			Local body:TGenericTemplateNode = TemplateBlock(usingStatement.body, model, parameters, diagnostics, parameterOwner, context)
			context.PopCleanup()
			If body Then result.children :+ [body]
			Return result
		End If
		Local flow:TBoundFlowStatement = TBoundFlowStatement(statement)
		If flow Then
			Local restoreSyntax:TRestoreDataStatementSyntax = TRestoreDataStatementSyntax(statement.syntax)
			If restoreSyntax Then
				Local restoreBinding:TDataRestoreBinding = model.ResolvedDataRestore(restoreSyntax)
				If Not restoreBinding Or Not restoreBinding.definition Or Not restoreBinding.definition.syntax Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericRestoredataResolvedDataDefinition())]
					Return Null
				End If
				Local restoreNode:TGenericTemplateNode = New TGenericTemplateNode
				restoreNode.kind = TEMPLATE_NODE_DATA
				restoreNode.identity = "restore"
				restoreNode.valueText = DataDefinitionIdentity(restoreBinding.definition.syntax, model)
				restoreNode.source = SourceLocation(statement.syntax, model)
				Return restoreNode
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_LOOP_CONTROL
			result.source = SourceLocation(statement.syntax, model)
			Local target:TCompilerGenericTemplateLoopContext
			Local exited:TExitStatementSyntax = TExitStatementSyntax(statement.syntax)
			If exited Then
				result.valueText = "exit"
				target = context.ResolveLoop(exited.label)
			Else
				Local continued:TContinueStatementSyntax = TContinueStatementSyntax(statement.syntax)
				If continued Then
					result.valueText = "continue"
					target = context.ResolveLoop(continued.label)
				End If
			End If
			If Not result.valueText.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3053", TBccMessages.GenericFlowStatementNotSupportedCanonicalTemplateBodies())]
				Return Null
			End If
			If Not target Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3053", TBccMessages.GenericResolvedCanonicalLoopTarget(result.valueText))]
				Return Null
			End If
			result.identity = target.identity
			Local cleanupDepth:Int = target.cleanupDepth
			If result.valueText = "continue" Then cleanupDepth = target.continueCleanupDepth
			Local cleanupEdges:TGenericTemplateNode = context.CleanupEdges(cleanupDepth)
			If cleanupEdges Then result.children = [cleanupEdges]
			Return result
		End If
		Local assignment:TBoundAssignmentStatement = TBoundAssignmentStatement(statement)
		If assignment Then
			Local assignmentSyntax:TAssignmentStatementSyntax = TAssignmentStatementSyntax(statement.syntax)
			Local indexedTargetSyntax:TIndexExpressionSyntax
			If assignmentSyntax Then indexedTargetSyntax = TIndexExpressionSyntax(assignmentSyntax.left)
			Local setter:TResolvedCall
			If assignment.indexAccess Then setter = assignment.indexAccess.resolvedCall
			If Not setter Then setter = assignment.resolvedCall
			If assignment.operatorText = "=" And indexedTargetSyntax And assignment.indexAccess And assignment.indexAccess.accessKind = INDEX_ACCESS_OPERATOR And setter And setter.routine Then
				Local call:TGenericTemplateNode = New TGenericTemplateNode
				call.kind = TEMPLATE_NODE_CALL
				call.valueText = setter.routine.name
				call.referencedSymbol = SymbolReference(setter.routine, model)
				' Index setters are retained only for their side effect. Unlike a
				' value-producing index expression, their type comes from the
				' selected routine declaration rather than the unbound left side.
				call.semanticType = TemplateType(setter.routine.declaredType, model, parameters, diagnostics, parameterOwner)
				call.source = SourceLocation(statement.syntax, model)
				call.children = New TGenericTemplateNode[indexedTargetSyntax.indexes.length + 2]
				call.children[0] = TemplateExpression(model.BoundExpression(indexedTargetSyntax.expression), model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
				For Local index:Int = 0 Until indexedTargetSyntax.indexes.length
					call.children[index + 1] = TemplateExpression(model.BoundExpression(indexedTargetSyntax.indexes[index]), model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
				Next
				call.children[call.children.length - 1] = TemplateExpression(assignment.value, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_EXPRESSION_STATEMENT
				result.source = call.source
				result.children = [call]
				Return result
			End If
			If assignment.resolvedCall And assignment.resolvedCall.routine Then
				Local operatorCall:TBoundCallExpression = New TBoundCallExpression
				operatorCall.boundKind = BOUND_EXPRESSION_CALL
				operatorCall.syntax = assignment.target.syntax
				operatorCall.semanticType = assignment.resolvedCall.returnType
				operatorCall.isSynthetic = True
				operatorCall.resolvedCall = assignment.resolvedCall
				operatorCall.receiver = assignment.target
				operatorCall.arguments = [assignment.value]
				Local call:TGenericTemplateNode = TemplateExpression(operatorCall, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
				If Not call Then Return Null
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_EXPRESSION_STATEMENT
				result.source = SourceLocation(statement.syntax, model)
				result.children = [call]
				Return result
			End If
			If assignment.operatorText <> "=" And assignment.operatorText <> ":+" And assignment.operatorText <> ":-" And assignment.operatorText <> ":*" And assignment.operatorText <> ":/" And assignment.operatorText <> ":~~" Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericSequentialAssignmentOperatorUnsupported(assignment.operatorText))]
				Return Null
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_ASSIGNMENT
			result.valueText = assignment.operatorText
			result.source = SourceLocation(statement.syntax, model)
			result.semanticType = TemplateType(assignment.target.semanticType, model, parameters, diagnostics, parameterOwner)
			Local target:TGenericTemplateNode = TemplateExpression(assignment.target, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			Local value:TGenericTemplateNode = TemplateExpression(assignment.value, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			If target And value Then result.children = [target, value]
			Return result
		End If
		Local expressionStatement:TBoundExpressionStatement = TBoundExpressionStatement(statement)
		If expressionStatement Then
			Local call:TBoundCallExpression = TBoundCallExpression(expressionStatement.expression)
			Local receiver:TBoundSelfExpression
			If call Then receiver = TBoundSelfExpression(call.receiver)
			If call And receiver And call.resolvedCall And call.resolvedCall.routine And call.resolvedCall.routine.name.ToLower() = "new" Then
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_CONSTRUCTOR_DELEGATION
				If receiver.isSuper Then result.valueText = "super" Else result.valueText = "self"
				result.source = SourceLocation(statement.syntax, model)
				result.referencedSymbol = SymbolReference(call.resolvedCall.routine, model)
				Local signature:TGenericTemplateNode = New TGenericTemplateNode
				signature.kind = TEMPLATE_NODE_BLOCK
				signature.valueText = "signature"
				signature.source = result.source
				For Local index:Int = 0 Until call.resolvedCall.parameterTypes.length
					Local parameter:TGenericTemplateNode = New TGenericTemplateNode
					parameter.kind = TEMPLATE_NODE_DECLARATION
					parameter.semanticType = TemplateType(call.resolvedCall.parameterTypes[index], model, parameters, diagnostics, parameterOwner)
					If index < call.resolvedCall.routine.parameters.length Then parameter.valueText = call.resolvedCall.routine.parameters[index].passingMode
					signature.children :+ [parameter]
				Next
				Local arguments:TGenericTemplateNode = New TGenericTemplateNode
				arguments.kind = TEMPLATE_NODE_BLOCK
				arguments.valueText = "arguments"
				arguments.source = result.source
				For Local argument:TBoundExpression = EachIn call.arguments
					Local templateArgument:TGenericTemplateNode = TemplateExpression(argument, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
					If templateArgument Then arguments.children :+ [templateArgument]
				Next
				result.children = [signature, arguments]
				Return result
			End If
			Local expression:TGenericTemplateNode = TemplateExpression(expressionStatement.expression, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			If Not expression Then Return Null
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_EXPRESSION_STATEMENT
			result.source = SourceLocation(statement.syntax, model)
			result.semanticType = TemplateType(expressionStatement.expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.children = [expression]
			Return result
		End If
		Local returnStatement:TBoundReturnStatement = TBoundReturnStatement(statement)
		If returnStatement Then
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_RETURN
			result.source = SourceLocation(statement.syntax, model)
			If returnStatement.expression Then
				result.semanticType = TemplateType(returnStatement.expression.semanticType, model, parameters, diagnostics, parameterOwner)
				Local expression:TGenericTemplateNode = TemplateExpression(returnStatement.expression, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
				If expression Then result.children = [expression]
			End If
			Local cleanupEdges:TGenericTemplateNode = context.CleanupEdges()
			If cleanupEdges Then result.children :+ [cleanupEdges]
			Return result
		End If
		Local yieldStatement:TBoundYieldStatement = TBoundYieldStatement(statement)
		If yieldStatement Then
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_YIELD
			result.source = SourceLocation(statement.syntax, model)
			result.semanticType = TemplateType(yieldStatement.expression.semanticType, model, parameters, diagnostics, parameterOwner)
			Local expression:TGenericTemplateNode = TemplateExpression(yieldStatement.expression, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			If expression Then result.children = [expression]
			result.identity = String(context.activeYieldExceptionFrameDepth)
			Local cleanupEdges:TGenericTemplateNode = context.CleanupEdges()
			If cleanupEdges Then result.children :+ [cleanupEdges]
			Return result
		End If
		Local throwStatement:TBoundThrowStatement = TBoundThrowStatement(statement)
		If throwStatement Then
			If Not throwStatement.expression Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3066", TBccMessages.GenericThrowRequiresBoundExpression())]
				Return Null
			End If
			Local expression:TGenericTemplateNode = TemplateExpression(throwStatement.expression, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			If Not expression Then Return Null
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_THROW
			result.source = SourceLocation(statement.syntax, model)
			result.semanticType = TemplateType(throwStatement.expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.children = [expression]
			Return result
		End If
		Local assertStatement:TBoundAssertStatement = TBoundAssertStatement(statement)
		If assertStatement Then
			If Not assertStatement.condition Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3067", TBccMessages.GenericAssertRequiresBoundCondition())]
				Return Null
			End If
			Local condition:TGenericTemplateNode = TemplateExpression(assertStatement.condition, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			If Not condition Then Return Null
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_ASSERT
			result.source = SourceLocation(statement.syntax, model)
			result.semanticType = TemplateType(assertStatement.condition.semanticType, model, parameters, diagnostics, parameterOwner)
			result.children = [condition]
			If assertStatement.message Then
				Local message:TGenericTemplateNode = TemplateExpression(assertStatement.message, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
				If Not message Then Return Null
				result.children :+ [message]
			End If
			Return result
		End If
		Local releaseStatement:TBoundReleaseStatement = TBoundReleaseStatement(statement)
		If releaseStatement Then
			If Not releaseStatement.expression Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3077", TBccMessages.GenericReleaseRequiresBoundIntegerExpression())]
				Return Null
			End If
			Local expression:TGenericTemplateNode = TemplateExpression(releaseStatement.expression, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
			If Not expression Then Return Null
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_RELEASE
			result.source = SourceLocation(statement.syntax, model)
			result.semanticType = TemplateType(releaseStatement.expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.children = [expression]
			Return result
		End If
		Local conditionalRegion:TBoundConditionalStatement = TBoundConditionalStatement(statement)
		If conditionalRegion Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3074", TBccMessages.GenericConditionalDirectivesRemainedSourceConfigurationApplied())]
			Return Null
		End If
		Local dataStatement:TBoundDataStatement = TBoundDataStatement(statement)
		If dataStatement Then
			Local definitionSyntax:TDefDataStatementSyntax = TDefDataStatementSyntax(statement.syntax)
			If definitionSyntax Then
				Local definition:TDataDefinition = model.DataDefinition(definitionSyntax)
				Local definitionNode:TGenericTemplateNode = New TGenericTemplateNode
				definitionNode.kind = TEMPLATE_NODE_DATA
				definitionNode.identity = "define"
				definitionNode.valueText = DataDefinitionIdentity(definitionSyntax, model)
				definitionNode.source = SourceLocation(statement.syntax, model)
				For Local expression:TBoundExpression = EachIn dataStatement.expressions
					Local valueNode:TGenericTemplateNode = TemplateExpression(expression, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
					If valueNode Then definitionNode.children :+ [valueNode]
				Next
				If definition And definition.labelName.length Then definitionNode.referencedSymbol = DataLabelReference(definition.labelName)
				Return definitionNode
			End If
			Local readSyntax:TReadDataStatementSyntax = TReadDataStatementSyntax(statement.syntax)
			If readSyntax Then
				Local operation:TDataReadOperation = model.DataReadOperation(readSyntax)
				If Not operation Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericReaddataAnalyzedTargetOperation())]
					Return Null
				End If
				Local readNode:TGenericTemplateNode = New TGenericTemplateNode
				readNode.kind = TEMPLATE_NODE_DATA
				readNode.identity = "read"
				readNode.source = SourceLocation(statement.syntax, model)
				For Local target:TDataReadTarget = EachIn operation.targets
					Local targetNode:TGenericTemplateNode = New TGenericTemplateNode
					targetNode.kind = TEMPLATE_NODE_BLOCK
					targetNode.valueText = String(target.conversionKind)
					targetNode.semanticType = TemplateType(target.targetType, model, parameters, diagnostics, parameterOwner)
					targetNode.source = SourceLocation(target.syntax, model)
					Local expressionNode:TGenericTemplateNode = TemplateExpression(target.expression, model, parameters, diagnostics, parameterOwner, context.localRoutineContext)
					If expressionNode Then targetNode.children = [expressionNode]
					readNode.children :+ [targetNode]
				Next
				Return readNode
			End If
		End If
		If statement.boundKind = BOUND_STATEMENT_ERROR Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericErroneousUnboundStatementBeRetainedCanonicalGenericTemplate())]
			Return Null
		End If
		Local unsupportedLocation:String
		If statement.syntax And statement.syntax.span Then unsupportedLocation = " at source offset " + statement.syntax.span.start
		diagnostics :+ [TCompilerDiagnostic.Create("BMXC3036", TBccMessages.GenericBoundStatementKindOutsideFirstGenericTemplateBodySlice(statement.boundKind, unsupportedLocation))]
		Return Null
	End Function

	Function TemplateExpression:TGenericTemplateNode(expression:TBoundExpression, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int = TEMPLATE_PARAMETER_OWNER_TYPE, localRoutineContext:TCompilerGenericLocalRoutineContext = Null)
		If Not localRoutineContext Then localRoutineContext = New TCompilerGenericLocalRoutineContext
		Local passthrough:TBoundPassthroughExpression = TBoundPassthroughExpression(expression)
		If passthrough Then Return TemplateExpression(passthrough.operand, model, parameters, diagnostics, parameterOwner, localRoutineContext)
		Local unary:TBoundUnaryExpression = TBoundUnaryExpression(expression)
		If unary Then
			Local unaryOperation:String = unary.operatorText.ToLower()
			If unaryOperation = "sizeof" Or unaryOperation = "alignof" Then
				Local measuredType:TSemanticType = unary.operandSemanticType
				If Not measuredType And unary.operand Then measuredType = unary.operand.semanticType
				If Not measuredType Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3037", TBccMessages.GenericResolvedOperandType(unary.operatorText))]
					Return Null
				End If
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_OPERATOR
				result.identity = "type-measure"
				result.valueText = unary.operatorText
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Local typeOperand:TGenericTemplateNode = New TGenericTemplateNode
				typeOperand.kind = TEMPLATE_NODE_BLOCK
				typeOperand.identity = "measured-type"
				typeOperand.semanticType = TemplateType(measuredType, model, parameters, diagnostics, parameterOwner)
				typeOperand.source = result.source
				If typeOperand.semanticType Then result.children = [typeOperand]
				Return result
			End If
			If unary.resolvedCall And unary.resolvedCall.routine Then
				Local operatorCall:TBoundCallExpression = New TBoundCallExpression
				operatorCall.boundKind = BOUND_EXPRESSION_CALL
				operatorCall.syntax = expression.syntax
				operatorCall.semanticType = unary.resolvedCall.returnType
				operatorCall.isSynthetic = True
				operatorCall.resolvedCall = unary.resolvedCall
				operatorCall.receiver = unary.operand
				Return TemplateExpression(operatorCall, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_OPERATOR
			result.valueText = unary.operatorText
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			Local operand:TGenericTemplateNode = TemplateExpression(unary.operand, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			If operand Then result.children = [operand]
			Return result
		End If
		Local binary:TBoundBinaryExpression = TBoundBinaryExpression(expression)
		If binary Then
			If binary.resolvedCall And binary.resolvedCall.routine Then
				Local operatorCall:TBoundCallExpression = New TBoundCallExpression
				operatorCall.boundKind = BOUND_EXPRESSION_CALL
				operatorCall.syntax = expression.syntax
				operatorCall.semanticType = binary.resolvedCall.returnType
				operatorCall.isSynthetic = True
				operatorCall.resolvedCall = binary.resolvedCall
				operatorCall.receiver = binary.left
				operatorCall.arguments = [binary.right]
				Return TemplateExpression(operatorCall, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_OPERATOR
			result.valueText = binary.operatorText
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			Local left:TGenericTemplateNode = TemplateExpression(binary.left, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			Local right:TGenericTemplateNode = TemplateExpression(binary.right, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			If left And right Then result.children = [left, right]
			Return result
		End If
		Local arrayLiteral:TBoundArrayLiteralExpression = TBoundArrayLiteralExpression(expression)
		If arrayLiteral Then
			Local arrayType:TArraySemanticType = TArraySemanticType(expression.semanticType)
			If Not arrayType Or arrayType.rank <> 1 Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3070", TBccMessages.GenericManagedArrayLiteralsRequireDimensionalContextualArrayType())]
				Return Null
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_ARRAY_LITERAL
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			result.identity = "literal" + result.source.start
			For Local element:TBoundExpression = EachIn arrayLiteral.elements
				Local elementNode:TGenericTemplateNode = TemplateExpression(element, model, parameters, diagnostics, parameterOwner, localRoutineContext)
				If elementNode Then result.children :+ [elementNode]
			Next
			Return result
		End If
		Local functionLiteral:TBoundFunctionLiteralExpression = TBoundFunctionLiteralExpression(expression)
		If functionLiteral Then
			Local closureType:TClosureSemanticType = TClosureSemanticType(expression.semanticType)
			Local callableType:TCallableSemanticType = TCallableSemanticType(expression.semanticType)
			If (Not closureType Or Not closureType.signature) And Not callableType Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC1240", TBccMessages.GenericFunctionLiteralCanonicalCallableTargetSourceFreeGenericBody())]
				Return Null
			End If
			If Not closureType And callableType And (functionLiteral.captures.length Or functionLiteral.capturesSelf) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC1240", TBccMessages.GenericThinFunctionLiteralCaptureLexicalStateSourceFreeGeneric())]
				Return Null
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_FUNCTION_LITERAL
			If closureType Then result.identity = "closure-literal:" + SourceLocation(expression.syntax, model).start Else result.identity = "function-literal:" + SourceLocation(expression.syntax, model).start
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			Local signature:TGenericTemplateNode = New TGenericTemplateNode
			signature.kind = TEMPLATE_NODE_BLOCK
			If closureType Then signature.valueText = "closure-literal-signature" Else signature.valueText = "function-literal-signature"
			signature.source = result.source
			Local literalParameterTypes:TSemanticType[]
			Local literalParameterModes:Int[]
			If closureType Then
				literalParameterTypes = closureType.signature.parameterTypes
				literalParameterModes = closureType.signature.parameterModes
			Else
				literalParameterTypes = callableType.parameterTypes
				literalParameterModes = callableType.parameterModes
			End If
			For Local index:Int = 0 Until literalParameterTypes.length
				Local parameterNode:TGenericTemplateNode = New TGenericTemplateNode
				parameterNode.kind = TEMPLATE_NODE_DECLARATION
				parameterNode.valueText = "arg" + index
				If closureType And index < closureType.parameterNames.length And closureType.parameterNames[index].length Then parameterNode.valueText = closureType.parameterNames[index]
				If functionLiteral.routine And index < functionLiteral.routine.parameters.length And functionLiteral.routine.parameters[index] And functionLiteral.routine.parameters[index].symbol Then parameterNode.valueText = functionLiteral.routine.parameters[index].symbol.name
				parameterNode.identity = PARAMETER_PASS_VALUE
				If index < literalParameterModes.length Then parameterNode.identity = literalParameterModes[index]
				parameterNode.semanticType = TemplateType(literalParameterTypes[index], model, parameters, diagnostics, parameterOwner)
				parameterNode.source = result.source
				signature.children :+ [parameterNode]
			Next
			Local bodyContext:TCompilerGenericTemplateBodyContext = New TCompilerGenericTemplateBodyContext
			Local literalBody:TGenericTemplateNode = TemplateBlock(functionLiteral.body, model, parameters, diagnostics, parameterOwner, bodyContext)
			If functionLiteral.captures.length Or functionLiteral.capturesSelf Then
				Local captureBlock:TGenericTemplateNode = New TGenericTemplateNode
				captureBlock.kind = TEMPLATE_NODE_BLOCK
				captureBlock.valueText = "closure-literal-captures"
				captureBlock.source = result.source
				If functionLiteral.capturesSelf Then
					Local selfCapture:TGenericTemplateNode = New TGenericTemplateNode
					selfCapture.kind = TEMPLATE_NODE_DECLARATION
					selfCapture.valueText = "Self"
					selfCapture.identity = "closure-capture-self"
					selfCapture.semanticType = TemplateType(functionLiteral.capturedSelfType, model, parameters, diagnostics, parameterOwner)
					selfCapture.source = result.source
					captureBlock.children :+ [selfCapture]
				End If
				For Local captured:TSymbol = EachIn functionLiteral.captures
					Local captureNode:TGenericTemplateNode = New TGenericTemplateNode
					captureNode.kind = TEMPLATE_NODE_DECLARATION
					captureNode.valueText = captured.name
					If captured.kind = SYMBOL_PARAMETER Then captureNode.identity = "closure-capture-parameter" Else captureNode.identity = "closure-capture-local"
					captureNode.semanticType = TemplateType(captured.declaredType, model, parameters, diagnostics, parameterOwner)
					captureNode.source = SourceLocation(captured.declaration, model)
					captureBlock.children :+ [captureNode]
				Next
				result.children = [signature, captureBlock, literalBody]
			Else
				result.children = [signature, literalBody]
			End If
			Return result
		End If
		Local conversion:TBoundConversionExpression = TBoundConversionExpression(expression)
		If conversion Then
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_CONVERSION
			result.valueText = conversion.conversionKind
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			Local operand:TGenericTemplateNode = TemplateExpression(conversion.operand, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			If operand Then result.children = [operand]
			Return result
		End If
		Local creation:TBoundNewExpression = TBoundNewExpression(expression)
		If creation Then
			' New T[n] carries the Array type on the expression, while createdType is T.
			Local semanticType:TTemplateTypeReference = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			Local source:TTemplateSourceLocation = SourceLocation(expression.syntax, model)
			If TArraySemanticType(expression.semanticType) Then Return TemplateArrayAllocation(semanticType, creation.dimensions, source, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_NEW
			result.semanticType = semanticType
			result.source = source
			If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
				result.referencedSymbol = SymbolReference(creation.resolvedConstructor.routine, model)
			If result.semanticType And (result.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS Or result.semanticType.runtimeKind = TEMPLATE_RUNTIME_STRUCT) And result.semanticType.runtimeAbiName.length And creation.resolvedConstructor.routine.parameters.length Then
					Local constructedType:TNamedSemanticType = TNamedSemanticType(creation.createdType)
					Local constructedOwner:TSymbol
					If constructedType Then constructedOwner = constructedType.symbol
					Local objectNewAbiName:String = OrdinaryConstructorObjectNewAbiName(creation.resolvedConstructor.routine, model, constructedOwner)
					If Not objectNewAbiName.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3062", TBccMessages.GenericParameterizedOrdinaryTypeConstructionGenericTemplateRequiresStableValue())]
						Return Null
					End If
					result.referencedSymbol.overloadKey = objectNewAbiName
					result.identity = "ordinary-constructor-signature"
					Local signature:TGenericTemplateNode = New TGenericTemplateNode
					signature.kind = TEMPLATE_NODE_BLOCK
					signature.valueText = "ordinary-constructor-signature"
					signature.source = result.source
					For Local parameter:TSemanticParameter = EachIn creation.resolvedConstructor.routine.parameters
						Local parameterNode:TGenericTemplateNode = New TGenericTemplateNode
						parameterNode.kind = TEMPLATE_NODE_DECLARATION
						parameterNode.semanticType = TemplateType(parameter.semanticType, model, parameters, diagnostics, parameterOwner)
						parameterNode.valueText = parameter.passingMode
						parameterNode.source = result.source
						signature.children :+ [parameterNode]
					Next
					result.children = [signature]
				End If
			End If
			Local constructorParameterCount:Int = creation.arguments.length
			If result.identity = "ordinary-constructor-signature" Then constructorParameterCount = creation.resolvedConstructor.routine.parameters.length
			For Local argumentIndex:Int = 0 Until constructorParameterCount
				Local argument:TBoundExpression
				If argumentIndex < creation.arguments.length Then argument = creation.arguments[argumentIndex]
				Local templateArgument:TGenericTemplateNode
				If result.identity = "ordinary-constructor-signature" Then
					templateArgument = TemplateResolvedCallArgument(argument, argumentIndex, creation.resolvedConstructor, model, parameters, diagnostics, parameterOwner, localRoutineContext)
				Else If TBoundOmittedArgumentExpression(argument) Then
					templateArgument = New TGenericTemplateNode
					templateArgument.kind = TEMPLATE_NODE_LITERAL
					templateArgument.identity = "omitted-constructor-argument"
					templateArgument.source = SourceLocation(argument.syntax, model)
				Else
					templateArgument = TemplateExpression(argument, model, parameters, diagnostics, parameterOwner, localRoutineContext)
				End If
				If templateArgument Then result.children :+ [templateArgument]
			Next
			Return result
		End If
		Local call:TBoundCallExpression = TBoundCallExpression(expression)
		If call Then
			Local structOperands:TBoundExpression[] = TExpressionBinder.DefaultStructComparatorOperands(call)
			If structOperands.length Then
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_OPERATOR
				result.valueText = "struct-compare"
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				For Local operand:TBoundExpression = EachIn structOperands
					Local templateOperand:TGenericTemplateNode = TemplateExpression(operand, model, parameters, diagnostics, parameterOwner, localRoutineContext)
					If Not templateOperand Then Return Null
					result.children :+ [templateOperand]
				Next
				Return result
			End If
			Local callableCallee:TCallableSemanticType
			Local closureCallee:TClosureSemanticType
			If call.callee Then callableCallee = TCallableSemanticType(call.callee.semanticType)
			If call.callee Then closureCallee = TClosureSemanticType(call.callee.semanticType)
			If (callableCallee Or closureCallee) And (Not call.resolvedCall Or Not call.resolvedCall.routine) Then
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_CALL
				If closureCallee Then
					result.identity = "closure-call"
					result.valueText = "closure"
				Else
					result.identity = "indirect-call"
					result.valueText = "callable"
				End If
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Local callee:TGenericTemplateNode = TemplateExpression(call.callee, model, parameters, diagnostics, parameterOwner, localRoutineContext)
				If callee Then result.children = [callee]
				For Local argument:TBoundExpression = EachIn call.arguments
					Local argumentNode:TGenericTemplateNode = TemplateExpression(argument, model, parameters, diagnostics, parameterOwner, localRoutineContext)
					If argumentNode Then result.children :+ [argumentNode]
				Next
				Return result
			End If
			If call.resolvedCall And call.resolvedCall.isDeferred Then
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_CALL
				result.valueText = "deferred-overload"
				result.semanticType = TemplateType(call.resolvedCall.returnType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Local candidates:TGenericTemplateNode = New TGenericTemplateNode
				candidates.kind = TEMPLATE_NODE_BLOCK
				candidates.valueText = "deferred-routine-candidates"
				candidates.source = result.source
				Local callee:TExpressionSyntax = call.syntax
				Local callSyntax:TCallExpressionSyntax = TCallExpressionSyntax(call.syntax)
				If callSyntax Then callee = callSyntax.callee
				Local memberCallee:TMemberAccessExpressionSyntax = TMemberAccessExpressionSyntax(callee)
				Local explicitReceiver:TBoundExpression = call.receiver
				If memberCallee Then explicitReceiver = model.BoundExpression(memberCallee.expression)
				For Local routine:TSymbol = EachIn call.resolvedCall.candidates
					If Not routine Or routine.genericArity > 0 Or OrdinaryRoutineHasUnsupportedCallingConvention(routine) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericDeferredGenericOverloadCandidateRequiresOrdinaryValueCallAbi())]
						Continue
					End If
					Local methodReceiver:TGenericTemplateNode
					Local dispatchIndex:Int = -1
					Local objectSlot:Int
					Local routineOwner:TSymbol
					If routine.containingScope Then routineOwner = routine.containingScope.owner
					If TExpressionBinder.IsInstanceRoutine(routine) And routineOwner And routineOwner.kind = SYMBOL_TYPE And Not routineOwner.genericArity Then
						Local receiverType:TSemanticType = routineOwner.declaredType
						If explicitReceiver Then
							receiverType = explicitReceiver.semanticType
							If TTypeParameterSemanticType(receiverType) Then receiverType = ConstrainedDispatchOwner(receiverType, routine, model)
						End If
						Local namedReceiver:TNamedSemanticType = TNamedSemanticType(receiverType)
						Local superReceiver:TBoundSelfExpression = TBoundSelfExpression(explicitReceiver)
						If Not namedReceiver Or Not namedReceiver.symbol Or namedReceiver.symbol.genericArity Or (superReceiver And superReceiver.isSuper) Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericDeferredGenericOverloadCallsRequireOrdinaryFreeRoutine())]
							Continue
						End If
						If explicitReceiver Then
							methodReceiver = TemplateExpression(explicitReceiver, model, parameters, diagnostics, parameterOwner, localRoutineContext)
						Else
							methodReceiver = New TGenericTemplateNode
							methodReceiver.kind = TEMPLATE_NODE_SELF
							methodReceiver.valueText = "self"
							methodReceiver.semanticType = TemplateType(receiverType, model, parameters, diagnostics, parameterOwner)
							methodReceiver.source = result.source
						End If
						If Not methodReceiver Then Continue
						objectSlot = OrdinaryObjectSlotKind(routine)
						If Not objectSlot Then
							dispatchIndex = OrdinaryClassDispatchIndex(routine, receiverType, model, diagnostics)
							If dispatchIndex < 0 Then Continue
						End If
						If TNameExpressionSyntax(callee) Then candidates.identity = "member-scope"
					End If
					Local stableAbiName:String
					If Not methodReceiver Then stableAbiName = OrdinaryRoutineAbiName(routine, model)
					If Not methodReceiver And Not stableAbiName.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericDeferredGenericOverloadCandidateStableLinkageIdentity(routine.QualifiedName()))]
						Continue
					End If
					Local candidate:TGenericTemplateNode = New TGenericTemplateNode
					candidate.kind = TEMPLATE_NODE_DECLARATION
					candidate.valueText = "deferred-routine-candidate"
					candidate.referencedSymbol = SymbolReference(routine, model)
					If methodReceiver Then
						candidate.kind = TEMPLATE_NODE_CALL
						If dispatchIndex >= 0 Then candidate.runtimeDispatchKind = TEMPLATE_DISPATCH_ORDINARY_CLASS
						candidate.runtimeDispatchIndex = dispatchIndex
						candidate.children = [methodReceiver]
						If objectSlot Then candidate.identity = "ordinary-object-slot"
						If explicitReceiver And Not StableSliceReceiver(explicitReceiver) Then
							If candidate.identity.length Then candidate.identity :+ ";"
							candidate.identity :+ "materialized-receiver:" + result.source.start
						End If
					Else
						candidate.referencedSymbol.overloadKey = stableAbiName
					End If
					candidate.semanticType = TemplateType(routine.declaredType, model, parameters, diagnostics, parameterOwner)
					candidate.source = result.source
					Local routineDeclaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(routine.declaration)
					If routineDeclaration And routineDeclaration.isMethod And routineOwner And routineOwner.kind = SYMBOL_STRUCT Then
						Local receiverNode:TGenericTemplateNode = New TGenericTemplateNode
						receiverNode.kind = TEMPLATE_NODE_DECLARATION
						receiverNode.valueText = "ordinary-struct-receiver"
						receiverNode.semanticType = TemplateType(routineOwner.declaredType, model, parameters, diagnostics, parameterOwner)
						receiverNode.source = result.source
						candidate.children :+ [receiverNode]
					End If
					For Local parameter:TSemanticParameter = EachIn routine.parameters
						If parameter.optional Or parameter.passingMode <> PARAMETER_PASS_VALUE Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericDeferredGenericOverloadCandidateRequiresNonOptionalValueParameters(routine.QualifiedName()))]
							Continue
						End If
						Local parameterNode:TGenericTemplateNode = New TGenericTemplateNode
						parameterNode.kind = TEMPLATE_NODE_DECLARATION
						parameterNode.valueText = parameter.passingMode
						parameterNode.semanticType = TemplateType(parameter.semanticType, model, parameters, diagnostics, parameterOwner)
						parameterNode.source = result.source
						candidate.children :+ [parameterNode]
					Next
					candidates.children :+ [candidate]
				Next
				result.children = [candidates]
				For Local argument:TBoundExpression = EachIn call.arguments
					Local templateArgument:TGenericTemplateNode = TemplateExpression(argument, model, parameters, diagnostics, parameterOwner, localRoutineContext)
					If templateArgument Then result.children :+ [templateArgument]
				Next
				Return result
			End If
			If call.resolvedCall And call.resolvedCall.routine And call.resolvedCall.routine.genericArity > 0 Then
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_CALL
				result.valueText = call.resolvedCall.routine.name
				result.referencedSymbol = SymbolReference(call.resolvedCall.routine, model)
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Local typeArguments:TGenericTemplateNode = New TGenericTemplateNode
				typeArguments.kind = TEMPLATE_NODE_BLOCK
				typeArguments.valueText = "routine-type-arguments"
				typeArguments.source = result.source
				For Local typeArgument:TSemanticType = EachIn call.resolvedCall.typeArguments
					Local argumentNode:TGenericTemplateNode = New TGenericTemplateNode
					argumentNode.kind = TEMPLATE_NODE_DECLARATION
					argumentNode.semanticType = TemplateType(typeArgument, model, parameters, diagnostics, parameterOwner)
					typeArguments.children :+ [argumentNode]
				Next
				result.children = [typeArguments]
				If call.receiver Then
					Local receiver:TGenericTemplateNode = TemplateExpression(call.receiver, model, parameters, diagnostics, parameterOwner, localRoutineContext)
					Local methodOwner:TSymbol
					If call.resolvedCall.routine.containingScope Then methodOwner = call.resolvedCall.routine.containingScope.owner
					Local declaringReceiver:TNamedSemanticType = TCompilerGenericInheritance.ConstructedOwnerType(call.receiver.semanticType, methodOwner, model)
					If receiver And declaringReceiver Then
						receiver.semanticType = TemplateType(declaringReceiver, model, parameters, diagnostics, parameterOwner)
						If receiver.semanticType And Not receiver.semanticType.runtimeAbiName.length And declaringReceiver.symbol And Not declaringReceiver.symbol.genericArity Then
							receiver.semanticType.runtimeAbiName = TCompilerDirectMethodAbi.OwnerAbiName(model, declaringReceiver.symbol)
							If declaringReceiver.symbol.kind = SYMBOL_STRUCT Then receiver.semanticType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Else receiver.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS
						End If
					End If
					If receiver Then result.children :+ [receiver]
				End If
				For Local argumentIndex:Int = 0 Until call.resolvedCall.routine.parameters.length
					Local argument:TBoundExpression
					If argumentIndex < call.arguments.length Then argument = call.arguments[argumentIndex]
					Local templateArgument:TGenericTemplateNode = TemplateResolvedCallArgument(argument, argumentIndex, call.resolvedCall, model, parameters, diagnostics, parameterOwner, localRoutineContext)
					If templateArgument Then result.children :+ [templateArgument]
				Next
				Return result
			End If
			If Not call.receiver And call.staticReceiverType And call.resolvedCall And call.resolvedCall.routine Then
				Local staticOwner:TSymbol
				If call.resolvedCall.routine.containingScope Then staticOwner = call.resolvedCall.routine.containingScope.owner
				Local staticReceiver:TNamedSemanticType = TNamedSemanticType(call.staticReceiverType)
				If staticOwner And staticReceiver And staticReceiver.typeArguments.length Then
					Local result:TGenericTemplateNode = New TGenericTemplateNode
					result.kind = TEMPLATE_NODE_CALL
					result.valueText = call.resolvedCall.routine.name
					result.referencedSymbol = SymbolReference(call.resolvedCall.routine, model)
					result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
					result.source = SourceLocation(expression.syntax, model)
					Local receiver:TGenericTemplateNode = New TGenericTemplateNode
					receiver.kind = TEMPLATE_NODE_BLOCK
					receiver.valueText = "static-type-receiver"
					receiver.semanticType = TemplateType(call.staticReceiverType, model, parameters, diagnostics, parameterOwner)
					receiver.source = result.source
					result.children = [receiver]
					For Local argumentIndex:Int = 0 Until call.resolvedCall.routine.parameters.length
						Local argument:TBoundExpression
						If argumentIndex < call.arguments.length Then argument = call.arguments[argumentIndex]
						Local templateArgument:TGenericTemplateNode = TemplateResolvedCallArgument(argument, argumentIndex, call.resolvedCall, model, parameters, diagnostics, parameterOwner, localRoutineContext)
						If templateArgument Then result.children :+ [templateArgument]
					Next
					Return result
				End If
			End If
			If Not call.receiver And call.resolvedCall And call.resolvedCall.routine Then
				Local routine:TSymbol = call.resolvedCall.routine
				If LocalRoutine(routine) Then Return TemplateLocalRoutineCall(expression, call, routine, model, parameters, diagnostics, parameterOwner, localRoutineContext)
				If OrdinaryRoutineHasUnsupportedCallingConvention(routine) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryRoutineCalledGenericTemplateRequiresOrdinaryCCalling(routine.QualifiedName()))]
					Return Null
				End If
				Local stableAbiName:String = OrdinaryRoutineAbiName(routine, model)
				If Not stableAbiName.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryRoutineCalledGenericTemplateRequiresPublishedImportedExternal(routine.QualifiedName()))]
					Return Null
				End If
				For Local parameter:TSemanticParameter = EachIn routine.parameters
					If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryRoutineCalledGenericTemplateUnsupportedParameterMode(routine.QualifiedName()))]
						Return Null
					End If
				Next
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_CALL
				result.valueText = routine.name
				result.referencedSymbol = SymbolReference(routine, model)
				result.referencedSymbol.overloadKey = stableAbiName
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Local signature:TGenericTemplateNode = New TGenericTemplateNode
				signature.kind = TEMPLATE_NODE_BLOCK
				signature.valueText = "ordinary-routine-signature"
				If routine.externalName.length And routine.externalName <> stableAbiName Then signature.identity = routine.externalName
				Local builtinStaticString:Int = routine.containingScope And routine.containingScope.owner And routine.containingScope.owner.name.ToLower() = "string" And stableAbiName.StartsWith("bbString")
				If (routine.originModule.ToLower() = "brl.blitz" And stableAbiName.StartsWith("bb")) Or builtinStaticString Then signature.valueText = "runtime-header-routine"
				signature.source = result.source
				For Local parameter:TSemanticParameter = EachIn routine.parameters
					Local parameterNode:TGenericTemplateNode = New TGenericTemplateNode
					parameterNode.kind = TEMPLATE_NODE_DECLARATION
					parameterNode.semanticType = TemplateType(parameter.semanticType, model, parameters, diagnostics, parameterOwner)
					parameterNode.valueText = parameter.passingMode
					parameterNode.source = result.source
					signature.children :+ [parameterNode]
				Next
				result.children = [signature]
				For Local argumentIndex:Int = 0 Until routine.parameters.length
					Local argument:TBoundExpression
					If argumentIndex < call.arguments.length Then argument = call.arguments[argumentIndex]
					Local templateArgument:TGenericTemplateNode = TemplateResolvedCallArgument(argument, argumentIndex, call.resolvedCall, model, parameters, diagnostics, parameterOwner, localRoutineContext)
					If templateArgument Then result.children :+ [templateArgument]
				Next
				Return result
			End If
			If Not call.receiver Or Not call.resolvedCall Or Not call.resolvedCall.routine Then
				Local unsupportedLocation:String
				If expression.syntax And expression.syntax.span Then unsupportedLocation = " at source offset " + expression.syntax.span.start
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3037", TBccMessages.GenericTemplateCallsRequireBoundInstanceReceiver(unsupportedLocation))]
				Return Null
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_CALL
			result.valueText = call.resolvedCall.routine.name
			result.referencedSymbol = SymbolReference(call.resolvedCall.routine, model)
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			result.children = New TGenericTemplateNode[call.resolvedCall.routine.parameters.length + 1]
			result.children[0] = TemplateExpression(call.receiver, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			For Local index:Int = 0 Until call.resolvedCall.routine.parameters.length
				Local argument:TBoundExpression
				If index < call.arguments.length Then argument = call.arguments[index]
				result.children[index + 1] = TemplateResolvedCallArgument(argument, index, call.resolvedCall, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			Next
			Local builtinReceiverName:String
			If IsBuiltinSemanticType(call.receiver.semanticType, "string") Then
				builtinReceiverName = "String"
			Else If TArraySemanticType(call.receiver.semanticType) Then
				builtinReceiverName = "Array"
			End If
			If builtinReceiverName.length Then
				Local builtinRoutineName:String = OrdinaryRoutineAbiName(call.resolvedCall.routine, model)
				If Not builtinRoutineName.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericBuiltinOperationStableRuntimeLinkageIdentity(builtinReceiverName, result.valueText))]
					Return Null
				End If
				Local builtinSignature:TGenericTemplateNode = New TGenericTemplateNode
				builtinSignature.kind = TEMPLATE_NODE_BLOCK
				builtinSignature.valueText = "runtime-header-routine"
				builtinSignature.source = result.source
				Local builtinReceiverParameter:TGenericTemplateNode = New TGenericTemplateNode
				builtinReceiverParameter.kind = TEMPLATE_NODE_DECLARATION
				builtinReceiverParameter.valueText = PARAMETER_PASS_VALUE
				builtinReceiverParameter.semanticType = result.children[0].semanticType
				builtinReceiverParameter.source = result.source
				builtinSignature.children = [builtinReceiverParameter]
				For Local parameter:TSemanticParameter = EachIn call.resolvedCall.routine.parameters
					If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericBuiltinOperationUnsupportedParameterMode(builtinReceiverName, result.valueText))]
						Return Null
					End If
					Local builtinParameter:TGenericTemplateNode = New TGenericTemplateNode
					builtinParameter.kind = TEMPLATE_NODE_DECLARATION
					builtinParameter.valueText = parameter.passingMode
					builtinParameter.semanticType = TemplateType(parameter.semanticType, model, parameters, diagnostics, parameterOwner)
					builtinParameter.source = result.source
					builtinSignature.children :+ [builtinParameter]
				Next
				result.children = [builtinSignature] + result.children
				result.referencedSymbol.overloadKey = builtinRoutineName
				Return result
			End If
			Local ordinaryReceiver:TNamedSemanticType = TNamedSemanticType(call.receiver.semanticType)
			' A constraint supplies the declaring slot before T is specialized. Upcast
			' only the call receiver so New T and the returned value retain their type.
			If result.children[0] And TTypeParameterSemanticType(call.receiver.semanticType) Then
				ordinaryReceiver = ConstrainedDispatchOwner(call.receiver.semanticType, call.resolvedCall.routine, model)
				If ordinaryReceiver Then
					Local upcast:TGenericTemplateNode = New TGenericTemplateNode
					upcast.kind = TEMPLATE_NODE_CONVERSION
					upcast.valueText = CONVERSION_REFERENCE
					upcast.semanticType = TemplateType(ordinaryReceiver, model, parameters, diagnostics, parameterOwner)
					upcast.source = result.children[0].source
					upcast.children = [result.children[0]]
					result.children[0] = upcast
				End If
			End If
			If result.children[0] And result.children[0].semanticType And result.children[0].semanticType.runtimeKind = TEMPLATE_RUNTIME_STRUCT And result.children[0].semanticType.runtimeAbiName.length And ordinaryReceiver And ordinaryReceiver.symbol And Not ordinaryReceiver.symbol.genericArity Then
				Local stableStructAbiName:String = OrdinaryStructRoutineAbiName(call.resolvedCall.routine, model)
				If Not stableStructAbiName.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryStructOperationStableDirectCallLinkageIdentity(result.valueText))]
					Return Null
				End If
				Local signature:TGenericTemplateNode = New TGenericTemplateNode
				signature.kind = TEMPLATE_NODE_BLOCK
				signature.valueText = "ordinary-routine-signature"
				signature.source = result.source
				Local receiverParameter:TGenericTemplateNode = New TGenericTemplateNode
				receiverParameter.kind = TEMPLATE_NODE_DECLARATION
				receiverParameter.valueText = "ordinary-struct-receiver"
				receiverParameter.semanticType = result.children[0].semanticType
				receiverParameter.source = result.source
				signature.children = [receiverParameter]
				For Local parameter:TSemanticParameter = EachIn call.resolvedCall.routine.parameters
					If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryStructOperationUnsupportedParameterMode(result.valueText))]
						Return Null
					End If
					Local parameterNode:TGenericTemplateNode = New TGenericTemplateNode
					parameterNode.kind = TEMPLATE_NODE_DECLARATION
					parameterNode.valueText = parameter.passingMode
					parameterNode.semanticType = TemplateType(parameter.semanticType, model, parameters, diagnostics, parameterOwner)
					parameterNode.source = result.source
					signature.children :+ [parameterNode]
				Next
				result.children = [signature] + result.children
				result.referencedSymbol.overloadKey = stableStructAbiName
				Return result
			End If
			If result.children[0] And result.children[0].semanticType And result.children[0].semanticType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE And result.children[0].semanticType.runtimeAbiName.length And ordinaryReceiver And ordinaryReceiver.symbol And ordinaryReceiver.symbol.kind = SYMBOL_INTERFACE And Not ordinaryReceiver.symbol.genericArity Then
				Local ordinaryValueAbi:Int = True
				For Local parameter:TSemanticParameter = EachIn call.resolvedCall.routine.parameters
					If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then ordinaryValueAbi = False; Exit
				Next
				If Not ordinaryValueAbi Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceOperationCalledGenericTemplateUnsupportedParameterMode(result.valueText))]
				Else If Not result.children[0].semanticType.runtimeAbiName.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceOperationPublishedDescriptorIdentity(result.valueText))]
				Else
					result.identity = "ordinary-interface-call"
					result.referencedSymbol.overloadKey = result.children[0].semanticType.runtimeAbiName
					result.runtimeDispatchIndex = OrdinaryInterfaceDispatchIndex(call.resolvedCall.routine, ordinaryReceiver, model, diagnostics)
					If result.runtimeDispatchIndex >= 0 Then result.runtimeDispatchKind = TEMPLATE_DISPATCH_ORDINARY_CLASS
				End If
			End If
			Local slotReceiver:TGenericTemplateNode = result.children[0]
			Local hasObjectSlots:Int = IsBuiltinSemanticType(call.receiver.semanticType, "object")
			If TTypeParameterSemanticType(call.receiver.semanticType) And call.resolvedCall.routine.containingScope Then
				Local objectBuiltin:TBuiltinSemanticType = model.BuiltinType("Object")
				hasObjectSlots = objectBuiltin And objectBuiltin.runtimeSymbol And call.resolvedCall.routine.containingScope.owner = objectBuiltin.runtimeSymbol
			End If
			If slotReceiver And slotReceiver.semanticType And slotReceiver.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS Then
				hasObjectSlots = slotReceiver.semanticType.runtimeAbiName.length Or slotReceiver.kind <> TEMPLATE_NODE_SELF Or slotReceiver.valueText <> "super"
			End If
			If hasObjectSlots And OrdinaryObjectSlotKind(call.resolvedCall.routine) Then
				result.identity = "ordinary-object-slot"
			Else If result.children[0] And result.children[0].semanticType And result.children[0].semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS And result.children[0].semanticType.runtimeAbiName.length And ordinaryReceiver And ordinaryReceiver.symbol And Not ordinaryReceiver.symbol.genericArity Then
				Local ordinaryValueAbi:Int = True
				For Local parameter:TSemanticParameter = EachIn call.resolvedCall.routine.parameters
					If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then ordinaryValueAbi = False; Exit
				Next
				If Not ordinaryValueAbi Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryTypeOperationCalledGenericTemplateUnsupportedParameterMode(result.valueText))]
				Else
					result.runtimeDispatchIndex = OrdinaryClassDispatchIndex(call.resolvedCall.routine, ordinaryReceiver, model, diagnostics)
					If result.runtimeDispatchIndex >= 0 Then result.runtimeDispatchKind = TEMPLATE_DISPATCH_ORDINARY_CLASS
				End If
			End If
			If result.children[0] And result.children[0].semanticType And result.children[0].semanticType.runtimeKind <> TEMPLATE_RUNTIME_INTERFACE And Not StableSliceReceiver(call.receiver) Then
				If result.identity.length Then result.identity :+ ";"
				result.identity :+ "materialized-receiver:" + result.source.start
			End If
			Return result
		End If
		Local selfExpression:TBoundSelfExpression = TBoundSelfExpression(expression)
		If selfExpression Then
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_SELF
			If selfExpression.isSuper Then result.valueText = "super" Else result.valueText = "self"
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			Local selfType:TNamedSemanticType = TNamedSemanticType(expression.semanticType)
			If result.semanticType And Not result.semanticType.runtimeAbiName.length And selfType And selfType.symbol And selfType.symbol.genericArity = 0 And selfType.typeArguments.length = 0 Then
				result.semanticType.runtimeAbiName = TCompilerDirectMethodAbi.OwnerAbiName(model, selfType.symbol)
				If selfType.symbol.kind = SYMBOL_INTERFACE Then
					result.semanticType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE
				Else If selfType.symbol.kind = SYMBOL_STRUCT Then
					result.semanticType.runtimeKind = TEMPLATE_RUNTIME_STRUCT
				Else
					result.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS
				End If
			End If
			result.source = SourceLocation(expression.syntax, model)
			Return result
		End If
		Local symbolExpression:TBoundSymbolExpression = TBoundSymbolExpression(expression)
		If symbolExpression Then
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			If symbolExpression.symbol And symbolExpression.symbol.kind = SYMBOL_CONST Then
				Local constant:TConstantValue = model.SymbolConstantValue(symbolExpression.symbol)
				If Not constant Or (constant.kind <> CONSTANT_VALUE_INTEGER And constant.kind <> CONSTANT_VALUE_FLOAT) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3037", TBccMessages.GenericConstReferenceRequiresScalarNumericCompileTimeValue(symbolExpression.symbol.QualifiedName()))]
					Return Null
				End If
				result.kind = TEMPLATE_NODE_LITERAL
				result.valueText = constant.DisplayValue()
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Return result
			End If
			If symbolExpression.symbol And symbolExpression.symbol.kind = SYMBOL_GLOBAL Then
				Local globalIdentity:String = RoutineGlobalIdentity(symbolExpression.symbol)
				If globalIdentity.length Then
					result.kind = TEMPLATE_NODE_NAME
					result.identity = globalIdentity
					result.valueText = symbolExpression.symbol.name
					result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
					result.source = SourceLocation(expression.syntax, model)
					Return result
				End If
				If GenericStaticOwner(symbolExpression.symbol) Then
					result.kind = TEMPLATE_NODE_NAME
					result.identity = "specialization-static"
					result.valueText = symbolExpression.symbol.name
					result.referencedSymbol = SymbolReference(symbolExpression.symbol, model)
					result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
					result.source = SourceLocation(expression.syntax, model)
					Return result
				End If
				Local globalAbiName:String = OrdinaryGlobalAbiName(symbolExpression.symbol, model)
				If Not globalAbiName.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericGlobalReferenceRequiresImportedExternalPublishedModuleAbi(symbolExpression.symbol.QualifiedName()))]
					Return Null
				End If
				result.kind = TEMPLATE_NODE_NAME
				result.identity = "ordinary-global"
				result.valueText = symbolExpression.symbol.name
				result.referencedSymbol = SymbolReference(symbolExpression.symbol, model)
				result.referencedSymbol.overloadKey = globalAbiName
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Return result
			End If
			result.kind = TEMPLATE_NODE_NAME
			If symbolExpression.symbol And symbolExpression.symbol.kind = SYMBOL_FIELD Then result.kind = TEMPLATE_NODE_MEMBER
			If symbolExpression.symbol Then result.valueText = symbolExpression.symbol.name
			If symbolExpression.symbol And symbolExpression.symbol.kind = SYMBOL_FIELD Then result.referencedSymbol = SymbolReference(symbolExpression.symbol, model)
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			Return result
		End If
		Local memberExpression:TBoundMemberExpression = TBoundMemberExpression(expression)
		If memberExpression Then
			If memberExpression.access And memberExpression.access.member And memberExpression.access.member.kind = SYMBOL_ENUM_MEMBER Then
				Local constant:TConstantValue = model.SymbolConstantValue(memberExpression.access.member)
				If Not constant Or constant.kind <> CONSTANT_VALUE_INTEGER Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3037", TBccMessages.GenericEnumMemberReferenceRequiresIntegralCompileTimeValue(memberExpression.access.member.QualifiedName()))]
					Return Null
				End If
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_LITERAL
				result.valueText = constant.DisplayValue()
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Return result
			End If
			If memberExpression.access And memberExpression.access.member And memberExpression.access.member.kind = SYMBOL_GLOBAL Then
				If GenericStaticOwner(memberExpression.access.member) Then
					Local result:TGenericTemplateNode = New TGenericTemplateNode
					result.kind = TEMPLATE_NODE_NAME
					result.identity = "specialization-static"
					result.valueText = memberExpression.access.member.name
					result.referencedSymbol = SymbolReference(memberExpression.access.member, model)
					result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
					result.source = SourceLocation(expression.syntax, model)
					Return result
				End If
				Local globalAbiName:String = OrdinaryGlobalAbiName(memberExpression.access.member, model)
				If Not globalAbiName.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericGlobalReferenceRequiresImportedExternalPublishedModuleAbi(memberExpression.access.member.QualifiedName()))]
					Return Null
				End If
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_NAME
				result.identity = "ordinary-global"
				result.valueText = memberExpression.access.member.name
				result.referencedSymbol = SymbolReference(memberExpression.access.member, model)
				result.referencedSymbol.overloadKey = globalAbiName
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Return result
			End If
			If (TArraySemanticType(memberExpression.receiver.semanticType) Or IsBuiltinSemanticType(memberExpression.receiver.semanticType, "string")) And memberExpression.access And memberExpression.access.member And memberExpression.access.member.name.ToLower() = "length" Then
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_ARRAY_LENGTH
				result.valueText = "length"
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Local receiver:TGenericTemplateNode = TemplateExpression(memberExpression.receiver, model, parameters, diagnostics, parameterOwner, localRoutineContext)
				If receiver Then result.children = [receiver]
				Return result
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_MEMBER
			If memberExpression.access And memberExpression.access.member Then
				result.valueText = memberExpression.access.member.name
				If memberExpression.access.member.kind = SYMBOL_FIELD Then result.referencedSymbol = SymbolReference(memberExpression.access.member, model)
			End If
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			Local receiver:TGenericTemplateNode = TemplateExpression(memberExpression.receiver, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			If receiver Then
				result.children = [receiver]
				If result.referencedSymbol And receiver.semanticType And receiver.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS And receiver.semanticType.runtimeAbiName.length Then
					Local fieldSymbol:TSymbol = memberExpression.access.member
					Local declaringOwner:TSymbol
					If fieldSymbol.containingScope Then declaringOwner = fieldSymbol.containingScope.owner
					If declaringOwner And declaringOwner.kind = SYMBOL_TYPE And Not declaringOwner.genericArity And (declaringOwner.isImported Or Not declaringOwner.isExternal) Then
						Local ownerAbi:String = TCompilerDirectMethodAbi.OwnerAbiName(model, declaringOwner)
						Local fieldAbi:String = ContainingFieldLinkageName(declaringOwner, fieldSymbol, model, ownerAbi)
						If fieldAbi.length Then
							result.identity = "ordinary-field-member"
							result.referencedSymbol.overloadKey = fieldAbi
							If Not declaringOwner.isImported And result.semanticType And result.semanticType.kind <> TEMPLATE_TYPE_STATIC_ARRAY And result.semanticType.kind <> TEMPLATE_TYPE_CALLABLE Then result.identity = "ordinary-field-address"
						End If
					End If
				End If
			End If
			Return result
		End If
		Local indexExpression:TBoundIndexExpression = TBoundIndexExpression(expression)
		If indexExpression Then
			If indexExpression.access And indexExpression.access.accessKind = INDEX_ACCESS_OPERATOR And indexExpression.access.resolvedCall And indexExpression.access.resolvedCall.routine Then
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_CALL
				result.valueText = indexExpression.access.resolvedCall.routine.name
				result.referencedSymbol = SymbolReference(indexExpression.access.resolvedCall.routine, model)
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				result.children = New TGenericTemplateNode[indexExpression.indexes.length + 1]
				result.children[0] = TemplateExpression(indexExpression.receiver, model, parameters, diagnostics, parameterOwner, localRoutineContext)
				For Local index:Int = 0 Until indexExpression.indexes.length
					result.children[index + 1] = TemplateExpression(indexExpression.indexes[index], model, parameters, diagnostics, parameterOwner, localRoutineContext)
				Next
				Return result
			End If
			If indexExpression.access And (indexExpression.access.accessKind = INDEX_ACCESS_RANGE_ARRAY Or indexExpression.access.accessKind = INDEX_ACCESS_RANGE_STRING) Then
				Local indexedRangeArray:TArraySemanticType = TArraySemanticType(indexExpression.receiver.semanticType)
				Local indexedRangeString:Int = indexExpression.access.accessKind = INDEX_ACCESS_RANGE_STRING And IsBuiltinSemanticType(indexExpression.receiver.semanticType, "string")
				If (Not indexedRangeString And (Not indexedRangeArray Or indexedRangeArray.rank <> 1)) Or indexExpression.indexes.length <> 1 Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3064", TBccMessages.GenericRangeSlicingRequiresClosedDimensionalManagedArrayStringReceiver())]
					Return Null
				End If
				' Format-29 represents this operation with the existing Array-slice node.
				' Its Range value therefore appears in both bound calls. Permit only
				' stable expressions so specialization never duplicates side effects.
				If Not StableSliceReceiver(indexExpression.receiver) Or Not StableSliceReceiver(indexExpression.indexes[0]) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3064", TBccMessages.GenericRangeSlicingRequiresStableReceiverRangeValueExpressions())]
					Return Null
				End If
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_ARRAY_SLICE
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Local receiver:TGenericTemplateNode = TemplateExpression(indexExpression.receiver, model, parameters, diagnostics, parameterOwner, localRoutineContext)
				Local rangeValue:TGenericTemplateNode = TemplateExpression(indexExpression.indexes[0], model, parameters, diagnostics, parameterOwner, localRoutineContext)
				Local length:TGenericTemplateNode = New TGenericTemplateNode
				length.kind = TEMPLATE_NODE_ARRAY_LENGTH
				length.valueText = "length"
				length.semanticType = TemplateType(model.BuiltinType("Int"), model, parameters, diagnostics, parameterOwner)
				length.source = result.source
				If receiver Then length.children = [receiver]
				Local lowerBound:TGenericTemplateNode = TemplateRangeBoundCall(indexExpression.access.rangeStartRoutine, rangeValue, [length], model, parameters, diagnostics, parameterOwner, result.source)
				Local upperBound:TGenericTemplateNode = TemplateRangeBoundCall(indexExpression.access.rangeEndRoutine, rangeValue, [length], model, parameters, diagnostics, parameterOwner, result.source)
				If receiver And lowerBound And upperBound Then result.children = [receiver, lowerBound, upperBound]
				Return result
			End If
			If Not indexExpression.access Or (indexExpression.access.accessKind <> INDEX_ACCESS_ARRAY And indexExpression.access.accessKind <> INDEX_ACCESS_STATIC_ARRAY And indexExpression.access.accessKind <> INDEX_ACCESS_STRING And indexExpression.access.accessKind <> INDEX_ACCESS_POINTER) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericElementAccessRequiresBoundStringManagedArrayStaticarrayRaw())]
				Return Null
			End If
			Local indexedArray:TArraySemanticType = TArraySemanticType(indexExpression.receiver.semanticType)
			If indexedArray And indexExpression.indexes.length <> indexedArray.rank Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericManagedArrayElementAccessIndexCountNotMatchRank())]
				Return Null
			End If
			If indexExpression.access.accessKind = INDEX_ACCESS_STATIC_ARRAY And indexExpression.indexes.length <> 1 Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericStaticarrayElementAccessRequiresIndex())]
				Return Null
			End If
			If indexExpression.access.accessKind = INDEX_ACCESS_POINTER Then
				Local pointerType:TPointerSemanticType = TPointerSemanticType(indexExpression.receiver.semanticType)
				If Not pointerType Or indexExpression.indexes.length <> 1 Or IsBuiltinSemanticType(pointerType.elementType, "void") Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericRawPointerElementAccessRequiresIndexNonVoidElement())]
					Return Null
				End If
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_ARRAY_ELEMENT
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			Local receiver:TGenericTemplateNode = TemplateExpression(indexExpression.receiver, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			If receiver Then result.children = [receiver]
			For Local boundIndex:TBoundExpression = EachIn indexExpression.indexes
				Local index:TGenericTemplateNode = TemplateExpression(boundIndex, model, parameters, diagnostics, parameterOwner, localRoutineContext)
				If index Then result.children :+ [index]
			Next
			If indexedArray And indexedArray.rank > 1 And Not StableSliceReceiver(indexExpression.receiver) Then result.identity = "materialized-receiver:" + result.source.start
			Return result
		End If
		Local sliceExpression:TBoundSliceExpression = TBoundSliceExpression(expression)
		If sliceExpression Then
			Local stringSlice:Int = IsBuiltinSemanticType(sliceExpression.receiver.semanticType, "string")
			If Not stringSlice And Not TArraySemanticType(sliceExpression.receiver.semanticType) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3064", TBccMessages.GenericSlicingRequiresStringManagedArrayReceiver())]
				Return Null
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_ARRAY_SLICE
			If stringSlice Then result.valueText = "string-slice"
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			If Not StableSliceReceiver(sliceExpression.receiver) Then result.identity = "materialized-receiver:" + result.source.start
			Local receiver:TGenericTemplateNode = TemplateExpression(sliceExpression.receiver, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			Local lowerBound:TGenericTemplateNode
			If sliceExpression.lowerBound Then
				lowerBound = TemplateExpression(sliceExpression.lowerBound, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			Else
				lowerBound = New TGenericTemplateNode
				lowerBound.kind = TEMPLATE_NODE_LITERAL
				lowerBound.valueText = "0"
				lowerBound.semanticType = TemplateType(model.BuiltinType("Int"), model, parameters, diagnostics, parameterOwner)
				lowerBound.source = result.source
			End If
			If sliceExpression.lowerFromEnd And lowerBound Then
				If stringSlice Then result.valueText :+ ";lower-from-end" Else lowerBound = TemplateFromEndBound(receiver, lowerBound, model, parameters, diagnostics, parameterOwner, result.source)
			End If
			Local upperBound:TGenericTemplateNode
			If sliceExpression.upperBound Then
				upperBound = TemplateExpression(sliceExpression.upperBound, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			Else
				upperBound = New TGenericTemplateNode
				If stringSlice Then upperBound.kind = TEMPLATE_NODE_LITERAL Else upperBound.kind = TEMPLATE_NODE_ARRAY_LENGTH
				If stringSlice Then upperBound.valueText = "0" Else upperBound.valueText = "length"
				upperBound.semanticType = TemplateType(model.BuiltinType("Int"), model, parameters, diagnostics, parameterOwner)
				upperBound.source = result.source
				If stringSlice Then result.valueText :+ ";upper-omitted" Else If receiver Then upperBound.children = [receiver]
			End If
			If sliceExpression.upperFromEnd And upperBound Then
				If stringSlice Then result.valueText :+ ";upper-from-end" Else upperBound = TemplateFromEndBound(receiver, upperBound, model, parameters, diagnostics, parameterOwner, result.source)
			End If
			If receiver And lowerBound And upperBound Then result.children = [receiver, lowerBound, upperBound]
			Return result
		End If
		Local literal:TBoundLiteralExpression = TBoundLiteralExpression(expression)
		If literal Then
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_LITERAL
			Local constant:TConstantValue = TConstantEvaluator.EvaluateExpressionValue(model, TExpressionSyntax(expression.syntax))
			If constant And constant.kind = CONSTANT_VALUE_STRING Then
				result.identity = "string-code-units"
				result.valueText = EncodeStringCodeUnits(constant.stringValue)
			Else If literal.token Then
				result.valueText = literal.token.text
			End If
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			Return result
		End If
		Local routineReference:TBoundRoutineReferenceExpression = TBoundRoutineReferenceExpression(expression)
		If routineReference Then
			If routineReference.receiver Then
				Return TemplateBoundMethodReference(routineReference, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			End If
			If Not routineReference.routine Or OrdinaryRoutineHasUnsupportedCallingConvention(routineReference.routine) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericCallableReferenceRequiresOrdinaryCCompatibleFreeRoutine())]
				Return Null
			End If
			If routineReference.routine.genericArity > 0 Then
				If routineReference.typeArguments.length <> routineReference.routine.genericArity Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericCallableReferenceRequiresCompleteExplicitTypeArgumentBinding())]
					Return Null
				End If
				Local result:TGenericTemplateNode = New TGenericTemplateNode
				result.kind = TEMPLATE_NODE_NAME
				result.identity = "generic-routine-callable-reference"
				result.valueText = routineReference.routine.name
				result.referencedSymbol = SymbolReference(routineReference.routine, model)
				result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
				result.source = SourceLocation(expression.syntax, model)
				Local typeArguments:TGenericTemplateNode = New TGenericTemplateNode
				typeArguments.kind = TEMPLATE_NODE_BLOCK
				typeArguments.valueText = "routine-type-arguments"
				typeArguments.source = result.source
				For Local typeArgument:TSemanticType = EachIn routineReference.typeArguments
					Local argumentNode:TGenericTemplateNode = New TGenericTemplateNode
					argumentNode.kind = TEMPLATE_NODE_DECLARATION
					argumentNode.semanticType = TemplateType(typeArgument, model, parameters, diagnostics, parameterOwner)
					typeArguments.children :+ [argumentNode]
				Next
				result.children = [typeArguments]
				If routineReference.staticReceiverType Then
					Local receiver:TGenericTemplateNode = New TGenericTemplateNode
					receiver.kind = TEMPLATE_NODE_DECLARATION
					receiver.valueText = "static-routine-owner"
					receiver.semanticType = TemplateType(routineReference.staticReceiverType, model, parameters, diagnostics, parameterOwner)
					receiver.source = result.source
					result.children :+ [receiver]
				End If
				Return result
			End If
			Local stableAbiName:String = OrdinaryRoutineAbiName(routineReference.routine, model)
			If Not stableAbiName.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericCallableReferenceRequiresPublishedImportedExternalNomangleLinkage(routineReference.routine.QualifiedName()))]
				Return Null
			End If
			Local result:TGenericTemplateNode = New TGenericTemplateNode
			result.kind = TEMPLATE_NODE_NAME
			result.identity = "ordinary-callable-reference"
			result.valueText = routineReference.routine.name
			result.referencedSymbol = SymbolReference(routineReference.routine, model)
			result.referencedSymbol.overloadKey = stableAbiName
			result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
			result.source = SourceLocation(expression.syntax, model)
			Return result
		End If
		If expression.boundKind = BOUND_EXPRESSION_OMITTED_ARGUMENT Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericOmittedGenericArgumentsBeResolvedAgainstTheirOptionalParameter())]
			Return Null
		End If
		If expression.boundKind = BOUND_EXPRESSION_ERROR Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericErroneousUnboundExpressionBeRetainedCanonicalGenericTemplate())]
			Return Null
		End If
		diagnostics :+ [TCompilerDiagnostic.Create("BMXC3037", TBccMessages.GenericBoundExpressionKindOutsideFirstGenericTemplateBodySlice(expression.boundKind))]
		Return Null
	End Function

	' A bound Method reference is a managed Function literal whose sole lexical
	' capture is the receiver. Representing it in the canonical generic template
	' this way reuses the established specialization closure environment and the
	' normal instance-call dispatcher. In particular, generic owner substitution,
	' virtual/interface dispatch, Var parameters and managed returns do not acquire
	' a second ABI merely because the Method was first-class.
	Function TemplateBoundMethodReference:TGenericTemplateNode(reference:TBoundRoutineReferenceExpression, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int, localRoutineContext:TCompilerGenericLocalRoutineContext)
		Local closureType:TClosureSemanticType = TClosureSemanticType(reference.semanticType)
		If Not reference.routine Or Not closureType Or Not closureType.signature Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericBoundMethodReferenceRequiresCompleteManagedClosureSignature())]
			Return Null
		End If
		If reference.routine.genericArity And reference.typeArguments.length <> reference.routine.genericArity Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericMethodReferenceRequiresCompleteExplicitTypeArgumentBinding())]
			Return Null
		End If

		Local receiverSymbol:TBoundSymbolExpression = TBoundSymbolExpression(reference.receiver)
		Local receiverSelf:TBoundSelfExpression = TBoundSelfExpression(reference.receiver)
		If receiverSymbol And (Not receiverSymbol.symbol Or (receiverSymbol.symbol.kind <> SYMBOL_PARAMETER And receiverSymbol.symbol.kind <> SYMBOL_LOCAL And receiverSymbol.symbol.kind <> SYMBOL_CATCH_PARAMETER)) Then receiverSymbol = Null
		Local computedReceiver:Int = Not receiverSymbol And Not receiverSelf
		Local ordinaryFieldGetter:String
		If computedReceiver Then
			Local fieldReceiver:TBoundMemberExpression = TBoundMemberExpression(reference.receiver)
			If fieldReceiver And fieldReceiver.access And fieldReceiver.access.member And fieldReceiver.access.member.kind = SYMBOL_FIELD Then
				Local fieldOwner:TNamedSemanticType = TNamedSemanticType(fieldReceiver.receiver.semanticType)
				If fieldOwner And fieldOwner.symbol And fieldOwner.symbol.genericArity = 0 And fieldOwner.symbol.kind = SYMBOL_TYPE Then
					Local declaringOwner:TSymbol = fieldOwner.symbol
					If fieldReceiver.access.member.containingScope And fieldReceiver.access.member.containingScope.owner Then declaringOwner = fieldReceiver.access.member.containingScope.owner
					If declaringOwner.isImported Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericComputedMethodReceiverFieldRequiresGetterPublishedDefiningSource())]
						Return Null
					End If
					ordinaryFieldGetter = TCompilerAbiNamer.FieldGetterAbiName(TCompilerDirectMethodAbi.OwnerAbiName(model, declaringOwner), fieldReceiver.access.member.name)
					If Not ordinaryFieldGetter.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericComputedMethodReceiverFieldStableOwnerAccessorAbi())]
						Return Null
					End If
				End If
			End If
		End If

		Local result:TGenericTemplateNode = New TGenericTemplateNode
		result.kind = TEMPLATE_NODE_FUNCTION_LITERAL
		result.identity = "bound-method-reference:" + SourceLocation(reference.syntax, model).start
		result.semanticType = TemplateType(reference.semanticType, model, parameters, diagnostics, parameterOwner)
		result.source = SourceLocation(reference.syntax, model)

		Local signature:TGenericTemplateNode = New TGenericTemplateNode
		signature.kind = TEMPLATE_NODE_BLOCK
		signature.valueText = "closure-literal-signature"
		signature.source = result.source
		For Local index:Int = 0 Until closureType.signature.parameterTypes.length
			Local parameterNode:TGenericTemplateNode = New TGenericTemplateNode
			parameterNode.kind = TEMPLATE_NODE_DECLARATION
			parameterNode.valueText = "arg" + index
			If index < closureType.parameterNames.length And closureType.parameterNames[index].length Then parameterNode.valueText = closureType.parameterNames[index]
			parameterNode.identity = PARAMETER_PASS_VALUE
			If index < closureType.signature.parameterModes.length Then parameterNode.identity = closureType.signature.parameterModes[index]
			parameterNode.semanticType = TemplateType(closureType.signature.parameterTypes[index], model, parameters, diagnostics, parameterOwner)
			parameterNode.source = result.source
			signature.children :+ [parameterNode]
		Next

		Local captureBlock:TGenericTemplateNode = New TGenericTemplateNode
		captureBlock.kind = TEMPLATE_NODE_BLOCK
		captureBlock.valueText = "closure-literal-captures"
		captureBlock.source = result.source
		Local capture:TGenericTemplateNode = New TGenericTemplateNode
		capture.kind = TEMPLATE_NODE_DECLARATION
		capture.semanticType = TemplateType(reference.receiver.semanticType, model, parameters, diagnostics, parameterOwner)
		capture.source = result.source
		If computedReceiver Then
			capture.valueText = "bmx_bound_receiver_" + result.source.start
			capture.identity = "closure-capture-bound-receiver"
			Local initializer:TGenericTemplateNode = TemplateExpression(reference.receiver, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			If Not initializer Then Return Null
			If ordinaryFieldGetter.length Then
				If initializer.kind <> TEMPLATE_NODE_MEMBER Or initializer.children.length <> 1 Or Not initializer.referencedSymbol Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericComputedMethodReceiverFieldCanonicalReadAccessorRecord())]
					Return Null
				End If
				initializer.identity = "ordinary-field-getter"
				initializer.referencedSymbol.overloadKey = ordinaryFieldGetter
			End If
			capture.children = [initializer]
		Else If receiverSelf Then
			capture.valueText = "Self"
			capture.identity = "closure-capture-self"
		Else
			capture.valueText = receiverSymbol.symbol.name
			If receiverSymbol.symbol.kind = SYMBOL_PARAMETER Or receiverSymbol.symbol.kind = SYMBOL_CATCH_PARAMETER Then capture.identity = "closure-capture-parameter" Else capture.identity = "closure-capture-local"
		End If
		captureBlock.children = [capture]

		Local resolved:TResolvedCall = New TResolvedCall
		resolved.routine = reference.routine
		resolved.returnType = closureType.signature.returnType
		resolved.typeArguments = reference.typeArguments
		resolved.parameterTypes = closureType.signature.parameterTypes
		resolved.argumentTypes = closureType.signature.parameterTypes
		Local call:TBoundCallExpression = New TBoundCallExpression
		call.boundKind = BOUND_EXPRESSION_CALL
		call.syntax = reference.syntax
		call.semanticType = closureType.signature.returnType
		call.isSynthetic = True
		call.resolvedCall = resolved
		call.receiver = reference.receiver
		For Local index:Int = 0 Until closureType.signature.parameterTypes.length
			Local argument:TBoundSymbolExpression = New TBoundSymbolExpression
			argument.boundKind = BOUND_EXPRESSION_SYMBOL
			argument.syntax = reference.syntax
			argument.semanticType = closureType.signature.parameterTypes[index]
			If index < reference.routine.parameters.length Then argument.symbol = reference.routine.parameters[index].symbol
			call.arguments :+ [argument]
		Next
		Local invocation:TGenericTemplateNode = TemplateExpression(call, model, parameters, diagnostics, parameterOwner, localRoutineContext)
		If Not invocation Then Return Null
		If computedReceiver Then
			Local receiverIndex:Int
			If invocation.children.length And invocation.children[0].kind = TEMPLATE_NODE_BLOCK Then receiverIndex = 1
			If receiverIndex >= invocation.children.length Or Not invocation.children[receiverIndex] Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericComputedMethodReferenceBoundInvocationReceiver())]
				Return Null
			End If
			Local receiver:TGenericTemplateNode = New TGenericTemplateNode
			receiver.kind = TEMPLATE_NODE_NAME
			receiver.valueText = capture.valueText
			receiver.semanticType = invocation.children[receiverIndex].semanticType
			receiver.source = result.source
			invocation.children[receiverIndex] = receiver
		End If

		Local statement:TGenericTemplateNode = New TGenericTemplateNode
		statement.source = result.source
		If closureType.signature.returnType = model.BuiltinType("Void") Then
			statement.kind = TEMPLATE_NODE_EXPRESSION_STATEMENT
		Else
			statement.kind = TEMPLATE_NODE_RETURN
			statement.semanticType = TemplateType(closureType.signature.returnType, model, parameters, diagnostics, parameterOwner)
		End If
		statement.children = [invocation]
		Local body:TGenericTemplateNode = New TGenericTemplateNode
		body.kind = TEMPLATE_NODE_BLOCK
		body.valueText = "routine-body"
		body.source = result.source
		body.children = [statement]
		result.children = [signature, captureBlock, body]
		Return result
	End Function

	Function TemplateFromEndBound:TGenericTemplateNode(receiver:TGenericTemplateNode, distance:TGenericTemplateNode, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int, source:TTemplateSourceLocation)
		Local length:TGenericTemplateNode = New TGenericTemplateNode
		length.kind = TEMPLATE_NODE_ARRAY_LENGTH
		length.valueText = "length"
		length.semanticType = TemplateType(model.BuiltinType("Int"), model, parameters, diagnostics, parameterOwner)
		length.source = source
		If receiver Then length.children = [receiver]
		Local result:TGenericTemplateNode = New TGenericTemplateNode
		result.kind = TEMPLATE_NODE_OPERATOR
		result.valueText = "-"
		result.semanticType = TemplateType(model.BuiltinType("Int"), model, parameters, diagnostics, parameterOwner)
		result.source = source
		result.children = [length, distance]
		Return result
	End Function

	Function GenericStaticOwner:Int(symbol:TSymbol)
		If Not symbol Or symbol.kind <> SYMBOL_GLOBAL Then Return False
		Local scope:TScope = symbol.containingScope
		While scope
			Local owner:TSymbol = scope.owner
			If owner And (owner.kind = SYMBOL_TYPE Or owner.kind = SYMBOL_STRUCT) Then
				If owner.genericArity > 0 Then Return True
				' During source-template publication the member scope can be bound
				' before the nominal symbol's cached arity is populated.  The
				' declaration remains authoritative in that phase.
				Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(owner.declaration)
				If declaration And declaration.header And declaration.header.genericParameters.length Then Return True
			End If
			scope = scope.parent
		Wend
		Return False
	End Function

	Function TemplateRangeBoundCall:TGenericTemplateNode(routine:TSymbol, receiver:TGenericTemplateNode, arguments:TGenericTemplateNode[], model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int, source:TTemplateSourceLocation)
		If Not routine Or Not receiver Then Return Null
		Local stableAbiName:String = OrdinaryStructRoutineAbiName(routine, model)
		If Not stableAbiName.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3064", TBccMessages.GenericStandardRangeBoundResolverStableStructAbi(routine.name))]
			Return Null
		End If
		Local result:TGenericTemplateNode = New TGenericTemplateNode
		result.kind = TEMPLATE_NODE_CALL
		result.valueText = routine.name
		result.referencedSymbol = SymbolReference(routine, model)
		result.referencedSymbol.overloadKey = stableAbiName
		result.semanticType = TemplateType(routine.declaredType, model, parameters, diagnostics, parameterOwner)
		result.source = source
		Local signature:TGenericTemplateNode = New TGenericTemplateNode
		signature.kind = TEMPLATE_NODE_BLOCK
		signature.valueText = "ordinary-routine-signature"
		signature.source = source
		Local receiverParameter:TGenericTemplateNode = New TGenericTemplateNode
		receiverParameter.kind = TEMPLATE_NODE_DECLARATION
		receiverParameter.valueText = "ordinary-struct-receiver"
		receiverParameter.semanticType = receiver.semanticType
		receiverParameter.source = source
		signature.children = [receiverParameter]
		For Local parameter:TSemanticParameter = EachIn routine.parameters
			Local parameterNode:TGenericTemplateNode = New TGenericTemplateNode
			parameterNode.kind = TEMPLATE_NODE_DECLARATION
			parameterNode.valueText = parameter.passingMode
			parameterNode.semanticType = TemplateType(parameter.semanticType, model, parameters, diagnostics, parameterOwner)
			parameterNode.source = source
			signature.children :+ [parameterNode]
		Next
		result.children = [signature, receiver]
		For Local argument:TGenericTemplateNode = EachIn arguments
			result.children :+ [argument]
		Next
		Return result
	End Function

	Function EncodeStringCodeUnits:String(value:String)
		Local result:String
		For Local index:Int = 0 Until value.length
			If index Then result :+ ","
			result :+ String.FromInt(value[index])
		Next
		Return result
	End Function

	Function StableSliceReceiver:Int(expression:TBoundExpression)
		Local passthrough:TBoundPassthroughExpression = TBoundPassthroughExpression(expression)
		If passthrough Then Return StableSliceReceiver(passthrough.operand)
		If TBoundSymbolExpression(expression) Then Return True
		Local member:TBoundMemberExpression = TBoundMemberExpression(expression)
		If member Then Return TBoundSelfExpression(member.receiver) <> Null
		Return False
	End Function

	Function OrdinaryRoutineAbiName:String(symbol:TSymbol, model:TSemanticModel)
		If Not symbol Or symbol.kind <> SYMBOL_ROUTINE Then Return ""
		' Imported Type functions are lowered as ordinary C routines and already
		' carry their authoritative linkage name in the compact interface. They
		' have no receiver and are therefore just as safe to retain as imported
		' module functions in a source-free template.
		If symbol.externalName.length Then Return TCompilerNativeDeclaration.LinkerName(symbol.externalName)
		If Not IsTopLevelRoutine(symbol) Then
			Local declaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(symbol.declaration)
			If Not declaration Or declaration.isMethod Then Return ""
		End If
		If symbol.isImported Then Return ""
		If symbol.metadata And symbol.metadata.Has("nomangle") Then Return TCompilerAbiNamer.RoutineName(model, symbol, "")
		If model And model.moduleName.length And symbol.visibility = VISIBILITY_PUBLIC Then Return TCompilerAbiNamer.RoutineName(model, symbol, "")
		Return OrdinaryPrivateRoutineDependencyAbiName(symbol, model)
	End Function

	Function OrdinaryPrivateRoutineDependencyAbiName:String(symbol:TSymbol, model:TSemanticModel)
		If Not symbol Then Return ""
		Local ownerIdentity:String = symbol.originModule
		If Not ownerIdentity.length And model Then ownerIdentity = model.moduleName
		If Not ownerIdentity.length Then ownerIdentity = "source:" + symbol.originPath
		If Not ownerIdentity.length And model And model.syntaxTree And model.syntaxTree.source Then ownerIdentity = "source:" + model.syntaxTree.source.path
		If Not ownerIdentity.length Then Return ""
		Local semanticIdentity:String = ownerIdentity.ToLower() + "::" + symbol.QualifiedName().ToLower() + "/result="
		If symbol.declaredType Then semanticIdentity :+ symbol.declaredType.DisplayName().ToLower()
		For Local parameter:TSemanticParameter = EachIn symbol.parameters
			semanticIdentity :+ ";" + parameter.passingMode + ":"
			If parameter.semanticType Then semanticIdentity :+ parameter.semanticType.DisplayName().ToLower()
		Next
		Local digest:String = TCompilerStableDigest.Sha256(semanticIdentity)
		Local readableName:String
		For Local ownerName:String = EachIn TCompilerAbiNamer.ContainingTypeNames(symbol)
			If readableName.length Then readableName :+ "_"
			readableName :+ ownerName.ToLower()
		Next
		If readableName.length Then readableName :+ "_"
		readableName :+ TCompilerAbiNamer.RoutineSourceName(symbol.name).ToLower()
		Return "bmx_generic_dependency_" + TCompilerAbiNamer.Sanitize(readableName) + "_" + digest[..16]
	End Function

	Function OrdinaryStructRoutineAbiName:String(symbol:TSymbol, model:TSemanticModel)
		If Not symbol Or symbol.kind <> SYMBOL_ROUTINE Then Return ""
		If symbol.externalName.length Then
			Local importedName:String = symbol.externalName
			' Compact interfaces publish generated Struct method identities without
			' their implementation-only leading underscore. Direct method calls use
			' the concrete implementation ABI, matching ordinary IR lowering.
			If symbol.isImported And Not importedName.StartsWith("_") Then importedName = "_" + importedName
			Return importedName
		End If
		If symbol.isImported Then Return ""
		Local owner:TSymbol
		If symbol.containingScope Then owner = symbol.containingScope.owner
		If Not owner Or owner.kind <> SYMBOL_STRUCT Then Return ""
		If model And model.moduleName.length And owner.visibility = VISIBILITY_PUBLIC Then
			Local result:String = TCompilerAbiNamer.RoutineName(model, symbol, "")
			If Not result.StartsWith("_") Then result = "_" + result
			Return result
		End If
		Return OrdinaryPrivateRoutineDependencyAbiName(symbol, model)
	End Function

	Function OrdinaryGlobalAbiName:String(symbol:TSymbol, model:TSemanticModel)
		If Not symbol Or symbol.kind <> SYMBOL_GLOBAL Then Return ""
		If symbol.externalName.length Then Return symbol.externalName
		If symbol.isImported Then Return ""
		If model And model.moduleName.length And symbol.visibility = VISIBILITY_PUBLIC Then Return TCompilerAbiNamer.GlobalName(model, symbol, "")
		If Not model Then Return ""
		Local ownerIdentity:String = model.moduleName
		If Not ownerIdentity.length And model.syntaxTree And model.syntaxTree.source Then ownerIdentity = "source:" + model.syntaxTree.source.path
		If Not ownerIdentity.length Then Return ""
		Local sourceIdentity:String = ownerIdentity + "::" + symbol.QualifiedName()
		If symbol.declaration And symbol.declaration.span Then sourceIdentity :+ "@" + symbol.declaration.span.start
		Return "bmx_private_global_" + TCompilerAbiNamer.Sanitize(symbol.name) + "_" + TCompilerStableDigest.Sha256(sourceIdentity)[..20]
	End Function

	Function LocalRoutine:Int(symbol:TSymbol)
		If Not symbol Or symbol.kind <> SYMBOL_ROUTINE Or symbol.genericArity Or Not symbol.containingScope Or Not symbol.containingScope.owner Or symbol.containingScope.owner.kind <> SYMBOL_ROUTINE Then Return False
		Local declaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(symbol.declaration)
		Return declaration And Not declaration.isMethod And declaration.signature
	End Function

	Function LocalRoutineIdentity:String(routine:TSymbol, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int)
		Local returnType:TTemplateTypeReference = TemplateType(routine.declaredType, model, parameters, diagnostics, parameterOwner)
		If Not returnType Then Return ""
		Local result:String = routine.name.ToLower() + "/result=" + returnType.CanonicalName() + ";parameters="
		For Local index:Int = 0 Until routine.parameters.length
			If index Then result :+ ","
			Local parameterType:TTemplateTypeReference = TemplateType(routine.parameters[index].semanticType, model, parameters, diagnostics, parameterOwner)
			If Not parameterType Then Return ""
			result :+ routine.parameters[index].passingMode + ":" + parameterType.CanonicalName()
		Next
		Return result
	End Function

	Function TemplateLocalRoutineCall:TGenericTemplateNode(expression:TBoundExpression, call:TBoundCallExpression, routine:TSymbol, model:TSemanticModel, parameters:TSymbol[], diagnostics:TCompilerDiagnostic[] Var, parameterOwner:Int, localRoutineContext:TCompilerGenericLocalRoutineContext)
		If Not localRoutineContext Then localRoutineContext = New TCompilerGenericLocalRoutineContext
		If call.arguments.length > routine.parameters.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3068", TBccMessages.GenericLocalRoutineInconsistentBoundArgumentList(routine.name))]
			Return Null
		End If
		For Local parameter:TSemanticParameter = EachIn routine.parameters
			If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3068", TBccMessages.GenericLocalRoutineRequiresValueVarParameters(routine.name))]
				Return Null
			End If
		Next
		Local identity:String = LocalRoutineIdentity(routine, model, parameters, diagnostics, parameterOwner)
		If Not identity.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3068", TBccMessages.GenericLocalRoutineClosedCanonicalSignature(routine.name))]
			Return Null
		End If
		Local result:TGenericTemplateNode = New TGenericTemplateNode
		result.kind = TEMPLATE_NODE_CALL
		result.valueText = routine.name
		result.referencedSymbol = SymbolReference(routine, model)
		result.semanticType = TemplateType(expression.semanticType, model, parameters, diagnostics, parameterOwner)
		result.source = SourceLocation(expression.syntax, model)
		Local signature:TGenericTemplateNode = New TGenericTemplateNode
		signature.kind = TEMPLATE_NODE_BLOCK
		signature.valueText = "local-routine-reference"
		signature.identity = identity
		signature.referencedSymbol = result.referencedSymbol
		signature.semanticType = TemplateType(routine.declaredType, model, parameters, diagnostics, parameterOwner)
		signature.source = SourceLocation(routine.declaration, model)
		For Local parameter:TSemanticParameter = EachIn routine.parameters
			Local parameterNode:TGenericTemplateNode = New TGenericTemplateNode
			parameterNode.kind = TEMPLATE_NODE_DECLARATION
			If parameter.symbol Then parameterNode.valueText = parameter.symbol.name
			parameterNode.identity = parameter.passingMode
			parameterNode.semanticType = TemplateType(parameter.semanticType, model, parameters, diagnostics, parameterOwner)
			parameterNode.source = signature.source
			If parameter.optional Then
				Local defaultValue:TGenericTemplateNode = TemplateDefaultValue(parameter, parameterNode.semanticType, model, parameters, diagnostics, parameterOwner)
				If defaultValue Then parameterNode.children = [defaultValue]
			End If
			signature.children :+ [parameterNode]
		Next
		If Not localRoutineContext.visiting.Contains(routine) And Not localRoutineContext.completed.Contains(routine) Then
			Local localBody:TBoundBlockStatement = model.BoundRoutineBody(routine)
			If Not localBody Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3068", TBccMessages.GenericLocalRoutineBoundSemanticBody(routine.name))]
				Return Null
			End If
			localRoutineContext.visiting.Insert(routine, routine)
			Local bodyContext:TCompilerGenericTemplateBodyContext = New TCompilerGenericTemplateBodyContext
			bodyContext.localRoutineContext = localRoutineContext
			Local templateBody:TGenericTemplateNode = TemplateBlock(localBody, model, parameters, diagnostics, parameterOwner, bodyContext)
			localRoutineContext.visiting.Remove(routine)
			If Not templateBody Then Return Null
			Local localNames:TMap = New TMap
			For Local parameter:TSemanticParameter = EachIn routine.parameters
				If parameter.symbol Then localNames.Insert(parameter.symbol.name.ToLower(), parameter)
			Next
			TGenericSpecializationSupport.CollectDeclaredLocalNames(templateBody, localNames)
			Local captures:TGenericTemplateNode[]
			If TGenericSpecializationSupport.ContainsTemplateNodeKind(templateBody, TEMPLATE_NODE_SELF) Or TGenericSpecializationSupport.ContainsImplicitSelfMember(templateBody) Then
				Local selfCapture:TGenericTemplateNode = New TGenericTemplateNode
				selfCapture.kind = TEMPLATE_NODE_DECLARATION
				selfCapture.identity = PARAMETER_PASS_VALUE
				selfCapture.valueText = "capture:self"
				selfCapture.source = signature.source
				If routine.containingScope And routine.containingScope.owner And routine.containingScope.owner.containingScope Then
					Local containingRoutine:TSymbol = routine.containingScope.owner
					Local containingOwner:TSymbol = containingRoutine.containingScope.owner
					If containingOwner Then selfCapture.semanticType = TemplateType(containingOwner.declaredType, model, parameters, diagnostics, parameterOwner)
				End If
				captures :+ [selfCapture]
			End If
			TGenericSpecializationSupport.CollectLocalRoutineCaptureNodes(templateBody, localNames, captures, New TMap)
			TGenericSpecializationSupport.AppendLocalRoutineCaptureArguments(templateBody, identity, captures)
			For Local capture:TGenericTemplateNode = EachIn captures
				signature.children :+ [capture]
			Next
			signature.valueText = "local-routine-signature"
			signature.children :+ [templateBody]
			localRoutineContext.completed.Insert(routine, signature)
		Else If localRoutineContext.completed.Contains(routine) Then
			Local completedSignature:TGenericTemplateNode = TGenericTemplateNode(localRoutineContext.completed.ValueForKey(routine))
			If completedSignature Then
				For Local completedChild:TGenericTemplateNode = EachIn completedSignature.children
					If completedChild.valueText = "capture:self" Or completedChild.valueText.StartsWith("capture:outer:") Then signature.children :+ [completedChild]
				Next
			End If
		End If
		result.children = [signature]
		For Local index:Int = 0 Until routine.parameters.length
			Local boundArgument:TBoundExpression
			If index < call.arguments.length Then boundArgument = call.arguments[index]
			Local templateArgument:TGenericTemplateNode = TemplateResolvedCallArgument(boundArgument, index, call.resolvedCall, model, parameters, diagnostics, parameterOwner, localRoutineContext)
			If Not templateArgument Then Return Null
			result.children :+ [templateArgument]
		Next
		For Local signatureChild:TGenericTemplateNode = EachIn signature.children
			If signatureChild.valueText <> "capture:self" And Not signatureChild.valueText.StartsWith("capture:outer:") Then Continue
			Local captureArgument:TGenericTemplateNode = New TGenericTemplateNode
			captureArgument.semanticType = signatureChild.semanticType
			captureArgument.source = result.source
			If signatureChild.valueText = "capture:self" Then
				captureArgument.kind = TEMPLATE_NODE_SELF
				captureArgument.valueText = "self"
			Else
				captureArgument.kind = TEMPLATE_NODE_NAME
				captureArgument.valueText = signatureChild.valueText[14..]
			End If
			result.children :+ [captureArgument]
		Next
		Return result
	End Function

	Function OrdinaryConstructorObjectNewAbiName:String(symbol:TSymbol, model:TSemanticModel, constructedOwner:TSymbol = Null)
		If Not symbol Or symbol.kind <> SYMBOL_ROUTINE Or symbol.name.ToLower() <> "new" Or Not symbol.parameters.length Then Return ""
		For Local parameter:TSemanticParameter = EachIn symbol.parameters
			If Not parameter Or (parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR) Then Return ""
		Next
		Local implementationName:String = symbol.externalName
		Local structConstructor:Int = symbol.containingScope And symbol.containingScope.owner And symbol.containingScope.owner.kind = SYMBOL_STRUCT
		If constructedOwner And constructedOwner.kind = SYMBOL_TYPE And symbol.containingScope And symbol.containingScope.owner <> constructedOwner Then
			Local ownerAbiName:String = TCompilerDirectMethodAbi.OwnerAbiName(model, constructedOwner)
			If Not ownerAbiName.length Or Not symbol.containingScope.owner Then Return ""
			implementationName = TCompilerAbiNamer.InheritedConstructorName(ownerAbiName, symbol)
		End If
		If Not implementationName.length And Not symbol.isImported Then
			If model And model.moduleName.length And TCompilerAbiNamer.HasPublishedContainingType(symbol) Then
				implementationName = TCompilerAbiNamer.RoutineName(model, symbol, "")
				If Not structConstructor And Not implementationName.StartsWith("_") Then implementationName = "_" + implementationName
			Else
				implementationName = OrdinaryPrivateRoutineDependencyAbiName(symbol, model)
			End If
		End If
		If Not implementationName.length Then Return ""
		Local result:String = implementationName + "_ObjectNew"
		If TCompilerAbiNamer.Sanitize(result) <> result Then Return ""
		Return result
	End Function

	Function OrdinaryRoutineHasUnsupportedCallingConvention:Int(symbol:TSymbol)
		If Not symbol Then Return False
		If symbol.interfaceRecord And symbol.interfaceRecord.flags.Contains("W") Then Return True
		Local declaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(symbol.declaration)
		If Not declaration Or Not declaration.signature Then Return False
		For Local token:TSyntaxToken = EachIn declaration.signature.modifierTokens
			If token.text.ToLower() = "stdcall" Then Return True
		Next
		Return False
	End Function

	Function IsTopLevelRoutine:Int(symbol:TSymbol)
		If Not symbol Then Return False
		Local scope:TScope = symbol.containingScope
		While scope
			If scope.owner And (scope.owner.kind = SYMBOL_TYPE Or scope.owner.kind = SYMBOL_STRUCT Or scope.owner.kind = SYMBOL_INTERFACE) Then Return False
			scope = scope.parent
		Wend
		Return True
	End Function

	Function IsLocalPrivateGenericType:Int(symbol:TSymbol)
		If Not symbol Or symbol.isImported Or symbol.visibility = VISIBILITY_PUBLIC Then Return False
		Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(symbol.declaration)
		Return declaration And declaration.header And declaration.header.genericParameters.length > 0
	End Function

	Function PrivateTypeTemplateModule:String(model:TSemanticModel)
		If model.syntaxTree And model.syntaxTree.source Then Return "source:" + model.syntaxTree.source.path.Replace(Chr(92), "/")
		Return model.moduleName
	End Function

	Function SymbolReference:TTemplateSymbolReference(symbol:TSymbol, model:TSemanticModel)
		If Not symbol Then Return Null
		Local result:TTemplateSymbolReference = New TTemplateSymbolReference
		result.moduleName = symbol.originModule
		If Not result.moduleName.length And model Then result.moduleName = model.moduleName
		If model And Not symbol.isImported Then
			Local owner:TSymbol = symbol
			If symbol.NamespaceKind() <> SYMBOL_NAMESPACE_TYPE And Not symbol.genericArity And symbol.containingScope Then owner = symbol.containingScope.owner
			If IsLocalPrivateGenericType(owner) Then result.moduleName = PrivateTypeTemplateModule(model)
		End If
		result.qualifiedName = symbol.QualifiedName()
		result.namespaceKind = symbol.NamespaceKind()
		If symbol.genericTemplateArtifact And symbol.genericTemplateArtifact.identity Then result.overloadKey = symbol.genericTemplateArtifact.identity.signatureKey
		If symbol.genericArity > 0 And Not result.overloadKey.length Then result.overloadKey = SymbolRoutineSignatureKey(model, symbol)
		If Not result.overloadKey.length Then result.overloadKey = symbol.externalName
		If Not result.overloadKey.length Then result.overloadKey = symbol.name.ToLower() + "/" + symbol.parameters.length
		Return result
	End Function

	Function DataLabelReference:TTemplateSymbolReference(labelName:String)
		Local result:TTemplateSymbolReference = New TTemplateSymbolReference
		result.qualifiedName = labelName
		result.namespaceKind = SYMBOL_NAMESPACE_VALUE
		Return result
	End Function

	Function DataDefinitionIdentity:String(syntax:TDefDataStatementSyntax, model:TSemanticModel)
		If Not syntax Then Return ""
		Local source:TTemplateSourceLocation = SourceLocation(syntax, model)
		If Not source Then Return String(syntax.span.start)
		Return source.path.ToLower() + ":" + source.start
	End Function

	Function SourceLocation:TTemplateSourceLocation(syntax:TSyntaxNode, model:TSemanticModel, document:TSourceDocumentModel = Null)
		If Not syntax Then Return Null
		Local result:TTemplateSourceLocation = New TTemplateSourceLocation
		If Not document Then document = SourceDocumentForSyntax(syntax, model)
		If document Then
			result.path = document.path
		Else If model And model.syntaxTree And model.syntaxTree.source Then
			result.path = model.syntaxTree.source.path
		End If
		If syntax.span Then
			result.start = syntax.span.start
			result.length = syntax.span.length
			Local source:TSourceText
			If document And document.tree Then source = document.tree.source Else If model And model.syntaxTree Then source = model.syntaxTree.source
			If source Then
				Local position:TSourcePosition = source.Position(syntax.span.start)
				result.line = position.line + 1
				result.column = position.column
			End If
		End If
		Return result
	End Function

	Function TemplateMetadata:TGenericTemplateMetadataEntry[](symbol:TSymbol, model:TSemanticModel)
		Local result:TGenericTemplateMetadataEntry[] = New TGenericTemplateMetadataEntry[0]
		If Not symbol Or Not symbol.metadata Then Return result
		Local declarationSource:TTemplateSourceLocation = SourceLocation(symbol.declaration, model)
		Local sourceText:TSourceText = SourceTextForSyntax(symbol.declaration, model)
		For Local sourceEntry:TDeclarationMetadataEntry = EachIn symbol.metadata.entries
			Local entry:TGenericTemplateMetadataEntry = New TGenericTemplateMetadataEntry
			entry.key = sourceEntry.key
			entry.value = sourceEntry.value
			entry.source = New TTemplateSourceLocation
			If declarationSource Then entry.source.path = declarationSource.path
			If sourceEntry.span Then
				entry.source.start = sourceEntry.span.start
				entry.source.length = sourceEntry.span.length
				If sourceText Then
					Local position:TSourcePosition = sourceText.Position(sourceEntry.span.start)
					entry.source.line = position.line + 1
					entry.source.column = position.column
				End If
			End If
			result :+ [entry]
		Next
		Return result
	End Function

	Function SourceTextForSyntax:TSourceText(syntax:TSyntaxNode, model:TSemanticModel)
		If Not syntax Or Not model Then Return Null
		Local document:TSourceDocumentModel = SourceDocumentForSyntax(syntax, model)
		If document And document.tree Then Return document.tree.source
		If model.syntaxTree Then Return model.syntaxTree.source
		Return Null
	End Function

	Function SourceDocumentForSyntax:TSourceDocumentModel(syntax:TSyntaxNode, model:TSemanticModel)
		If Not syntax Or Not model Then Return Null
		If activeSourceLocator And activeSourceLocator.model = model Then Return activeSourceLocator.DocumentForSyntax(syntax)
		If model.snapshot Then
			For Local document:TSourceDocumentModel = EachIn model.snapshot.documents
				If Not document Or Not document.tree Then Continue
				Local navigator:TSyntaxNavigator = TSyntaxNavigator.Create(document.tree)
				If navigator And navigator.ContainsNode(syntax) Then Return document
			Next
		End If
		Return Null
	End Function

End Type
