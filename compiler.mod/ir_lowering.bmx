' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "ir_expression_lowering.bmx"

Type TCompilerIrLowerer Extends TCompilerIrExpressionLowerer
	Function Lower:TCompilerIrModule(analysis:TLanguageAnalysis, options:TCompilerOptions, diagnostics:TCompilerDiagnostic[] Var, genericPlan:TCompilerGenericApplicationPlan = Null)
		Local profile:TCompilerIrLoweringProfile
		Return LowerProfiled(analysis, options, diagnostics, genericPlan, profile)
	End Function

	Function LowerProfiled:TCompilerIrModule(analysis:TLanguageAnalysis, options:TCompilerOptions, diagnostics:TCompilerDiagnostic[] Var, genericPlan:TCompilerGenericApplicationPlan, profile:TCompilerIrLoweringProfile Var)
		Local lowerer:TCompilerIrLowerer = New TCompilerIrLowerer
		lowerer.analysis = analysis
		lowerer.options = options
		lowerer.genericPlan = genericPlan
		profile = New TCompilerIrLoweringProfile
		Local started:Int = MilliSecs()
		lowerer.InitializeDocuments()
		profile.initializationMilliseconds = MilliSecs() - started
		profile.documentCount = lowerer.documents.length
		If analysis And analysis.snapshot Then profile.interfaceCount = analysis.snapshot.interfaces.length
		lowerer.result = New TCompilerIrModule
		If analysis And analysis.syntaxTree Then lowerer.result.path = analysis.syntaxTree.source.path
		started = MilliSecs()
		If Not lowerer.ValidateConfiguredSyntaxInvariant() Then
			profile.inputMilliseconds = MilliSecs() - started
			diagnostics = lowerer.diagnostics
			Return lowerer.result
		End If
		If options Then
			lowerer.result.targetPlatform = options.targetPlatform
			lowerer.result.targetArchitecture = options.targetArchitecture
			lowerer.result.buildMode = options.buildMode
			lowerer.result.gdbDebug = options.gdbDebug
			lowerer.result.embeddedMulticore = options.embeddedMulticore
		End If
		lowerer.compilationNoDebug = lowerer.CompilationHasNoDebug()
		lowerer.CollectNativeHeaders()
		lowerer.CollectIncbinRequests()
		profile.inputMilliseconds = MilliSecs() - started
		started = MilliSecs()
		lowerer.BuildGenericSpecializationReferences()
		profile.genericReferenceMilliseconds = MilliSecs() - started
		started = MilliSecs()
		lowerer.PrepareDirectMethodLayoutAbis()
		lowerer.BuildEnumShells()
		lowerer.BuildImportedEnumShells()
		lowerer.BuildStructShells()
		lowerer.ResolveGenericStructRuntimeLayouts()
		lowerer.BuildInterfaceShells()
		lowerer.ResolveGenericInterfaceRuntimeParents()
		lowerer.BuildClassShells()
		profile.typeShellMilliseconds = MilliSecs() - started
		started = MilliSecs()
		lowerer.BuildFunctionShells()
		profile.functionShellMilliseconds = MilliSecs() - started
		started = MilliSecs()
		lowerer.BuildClosureCapturePlans()
		profile.closureMilliseconds = MilliSecs() - started
		started = MilliSecs()
		lowerer.BuildInterfaceImplementations()
		lowerer.ValidateTopLevelDeclarations()
		lowerer.BuildDataSection()
		profile.interfaceMilliseconds = MilliSecs() - started
		started = MilliSecs()
		lowerer.LowerFunctionBodies()
		lowerer.PublishInheritedConstructorHelpers()
		lowerer.RefreshImportedClassLayouts()
		profile.bodyMilliseconds = MilliSecs() - started
		started = MilliSecs()
		lowerer.BuildCoverageCatalog()
		If lowerer.compilationNoDebug Then lowerer.result.debugSources = New TCompilerIrDebugSource[0]
		lowerer.ValidateStructConstructorChains()
		lowerer.BuildInitializationPlan()
		profile.finalizationMilliseconds = MilliSecs() - started
		diagnostics = lowerer.diagnostics
		Return lowerer.result
	End Function

	Method ValidateConfiguredSyntaxInvariant:Int()
		For Local document:TSourceDocumentModel = EachIn documents
			If Not document Or Not document.tree Then Continue
			For Local token:TSyntaxToken = EachIn document.tree.root.tokens
				If token.kind <> TOKEN_DIRECTIVE Then Continue
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC0002", TBccMessages.CompilerConditionalDirectivesRemained(), document.path, token.span)]
				Return False
			Next
		Next
		Return True
	End Method

	Method BuildDataSection()
		If Not analysis Or Not analysis.model Or Not analysis.model.dataSection Then Return
		For Local item:TDataItem = EachIn analysis.model.dataSection.items
			If Not item Or Not item.constantValue Then Continue
			' Generic declarations carry their own source-free Data records and
			' emit a specialization-owned table. Do not duplicate those values
			' in the ordinary source unit's cursor.
			If GenericTemplateOwnsDataItem(item, analysis.model.globalScope) Then Continue
			Local irItem:TCompilerIrDataItem = New TCompilerIrDataItem
			irItem.source = SourceOf(item.syntax)
			Local dataTypeName:String
			Local dataEnum:TCompilerIrEnum = EnumForType(item.semanticType)
			If dataEnum Then
				dataTypeName = dataEnum.underlyingType.ToLower()
			Else If item.semanticType Then
				dataTypeName = TypeName(item.semanticType).ToLower()
			End If
			Select dataTypeName
				Case "byte"; irItem.typeTag = "b"; irItem.unionField = "b"
				Case "short"; irItem.typeTag = "s"; irItem.unionField = "s"
				Case "int"; irItem.typeTag = "i"; irItem.unionField = "i"
				Case "uint"; irItem.typeTag = "u"; irItem.unionField = "u"
				Case "long"; irItem.typeTag = "l"; irItem.unionField = "l"
				Case "ulong"; irItem.typeTag = "y"; irItem.unionField = "y"
				Case "size_t"; irItem.typeTag = "z"; irItem.unionField = "z"
				Case "longint"; irItem.typeTag = "v"; irItem.unionField = "v"
				Case "ulongint"; irItem.typeTag = "e"; irItem.unionField = "e"
				Case "float"; irItem.typeTag = "f"; irItem.unionField = "f"
				Case "double"; irItem.typeTag = "d"; irItem.unionField = "d"
				Case "string"
					irItem.typeTag = "$"
					irItem.unionField = "t"
					irItem.stringLiteralId = RegisterStringValue(item.constantValue.stringValue, irItem.source).literalId
			End Select
			If Not irItem.typeTag.length Then
				AddUnsupported("BMXC1221", TBccMessages.IrLoweringDataItemTypeHasNoRuntimeRepresentation(dataTypeName), item.syntax)
				Continue
			End If
			If Not irItem.stringLiteralId.length Then irItem.valueText = item.constantValue.DisplayValue()
			result.dataItems :+ [irItem]
		Next
	End Method

	Method LowerFunctionBodies()
		If Not analysis Or Not analysis.model Or result.functions.length = 0 Then Return
		nextSymbolId = 0
		currentRoutine = result.functions[0]
		currentRoutineSymbol = Null
		currentIncomingClosureCapturePlan = Null
		currentOwnedClosureCapturePlan = moduleClosureCapturePlan
		' Module statements may directly read or assign Type/Struct-owned
		' Globals. Publish all of those storage identities before lowering the
		' module body, just as routine bodies require them to be available
		' independently of source traversal order.
		RegisterAllTypeStaticSymbols()
		result.functions[0].body = LowerBlock(analysis.model.boundGlobalBody)
		If moduleClosureCapturePlan Then PrependCaptureEnvironment(result.functions[0], moduleClosureCapturePlan)
		LowerExternalConstants(result.functions[0].body)
		LowerTypeStaticDeclarations(result.functions[0].body)
		BuildDebugScope(result.functions[0])
		LowerFieldInitializers()
		For Local symbol:TSymbol = EachIn routineSymbols
			Local routine:TCompilerIrFunction = TCompilerIrFunction(functionsBySymbol.ValueForKey(symbol))
			If Not routine Then Continue
			nextSymbolId = 0
			currentRoutine = routine
			currentRoutineSymbol = symbol
			currentOwnedClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByOwner.ValueForKey(symbol))
			currentIncomingClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByLiteral.ValueForKey(symbol))
			currentReceiver = Null
			currentClass = Null
			currentStruct = Null
			If routine.isMethod Then
				currentReceiver = New TCompilerIrParameter
				currentReceiver.symbolId = "self"
				currentReceiver.name = "self"
				Local owner:TCompilerIrClass = ClassById(routine.ownerClassId)
				If owner Then
					currentClass = owner
					currentReceiver.semanticType = owner.semanticType
				Else If routine.ownerStructId.length Then
					currentStruct = StructById(routine.ownerStructId)
					If currentStruct Then
						currentReceiver.semanticType = currentStruct.semanticType
						currentReceiver.passingMode = PARAMETER_PASS_VAR
					End If
				Else If routine.ownerInterfaceId.length Then
					Local ownerInterface:TCompilerIrInterface = InterfaceById(routine.ownerInterfaceId)
					If ownerInterface Then currentReceiver.semanticType = ownerInterface.semanticType
				End If
				routine.receiver = currentReceiver
			End If
			Local parameterOffset:Int
			Local functionLiteralSyntax:TFunctionLiteralExpressionSyntax = TFunctionLiteralExpressionSyntax(symbol.declaration)
			If functionLiteralSyntax And TClosureSemanticType(analysis.model.ExpressionType(functionLiteralSyntax)) Then
				routine.isClosureInvoke = True
				parameterOffset = 1
			End If
			routine.parameters = New TCompilerIrParameter[symbol.parameters.length + parameterOffset]
			If parameterOffset Then
				Local environmentParameter:TCompilerIrParameter = New TCompilerIrParameter
				environmentParameter.symbolId = routine.functionId + "_environment"
				environmentParameter.name = "environment"
				environmentParameter.semanticType = "Object"
				routine.parameters[0] = environmentParameter
			End If
			Local routineDeclaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(symbol.declaration)
			For Local index:Int = 0 Until symbol.parameters.length
				Local parameter:TSemanticParameter = symbol.parameters[index]
				Local irParameter:TCompilerIrParameter = New TCompilerIrParameter
				If parameter And parameter.symbol Then
					irParameter.symbolId = RegisterSymbol(parameter.symbol, "p")
					irParameter.name = parameter.symbol.name
					irParameter.semanticType = TypeName(parameter.semanticType)
					irParameter.passingMode = parameter.passingMode
					If parameter.passingMode = PARAMETER_PASS_VAR Then byReferenceSymbols.Insert(parameter.symbol, parameter.symbol)
					irParameter.isOptional = parameter.optional
					PopulateParameterDefault(irParameter, parameter)
					PopulateParameterShape(irParameter, parameter.semanticType)
					If routineDeclaration And routineDeclaration.signature And index < routineDeclaration.signature.parameters.length Then
						ApplyCallableParameterNames(irParameter.callableParameters, routineDeclaration.signature.parameters[index].callableType)
					End If
				End If
				routine.parameters[index + parameterOffset] = irParameter
			Next
			' Class layouts are cloned before routine bodies populate their exact
			' parameter IR. Update every effective slot that targets this routine,
			' including copies inherited by already-completed derived classes.
			For Local irClass:TCompilerIrClass = EachIn result.classes
				For Local slot:TCompilerIrClassFunctionSlot = EachIn irClass.functionSlots
					If slot.functionId = routine.functionId Then slot.parameters = routine.parameters
				Next
			Next
			Local boundBody:TBoundBlockStatement = analysis.model.BoundRoutineBody(symbol)
			Local firstStatement:Int
			If routine.lifecycleKind = IR_LIFECYCLE_CONSTRUCTOR Then firstStatement = CaptureConstructorChain(routine, boundBody)
			If Not routine.isAbstract Then
				routine.body = LowerBlock(boundBody, firstStatement)
				Local ownerCapturePlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByOwner.ValueForKey(symbol))
				If ownerCapturePlan Then PrependCaptureEnvironment(routine, ownerCapturePlan)
			End If
			If routine.isIteratorFactory And Not routine.isAbstract Then BuildIteratorStateMachine(symbol, routine)
			BuildDebugScope(routine)
			currentReceiver = Null
			currentRoutine = Null
			currentRoutineSymbol = Null
			currentIncomingClosureCapturePlan = Null
			currentOwnedClosureCapturePlan = Null
			currentClass = Null
			currentStruct = Null
		Next
	End Method

	Method BuildIteratorStateMachine(symbol:TSymbol, factory:TCompilerIrFunction)
		If Not symbol Or Not factory Or Not factory.body Or Not symbol.iteratorElementType Then Return
		Local stateClass:TCompilerIrClass = New TCompilerIrClass
		stateClass.classId = "cls" + nextClassId
		nextClassId :+ 1
		stateClass.name = "$IteratorState_" + factory.functionId
		stateClass.semanticType = stateClass.name
		stateClass.visibility = VISIBILITY_PRIVATE
		stateClass.source = factory.source
		stateClass.hasManagedFields = True
		result.classes :+ [stateClass]

		factory.iteratorStateClassId = stateClass.classId
		factory.iteratorStateFieldId = factory.functionId + "_iterator_state"
		factory.iteratorCurrentFieldId = factory.functionId + "_iterator_current"
		AppendIteratorField(stateClass, factory.iteratorStateFieldId, "$State", "Int", factory.source)
		AppendIteratorField(stateClass, factory.iteratorCurrentFieldId, "$Current", factory.iteratorElementType, factory.source)
		If factory.receiver Then
			factory.iteratorSelfFieldId = factory.functionId + "_iterator_self"
			AppendIteratorField(stateClass, factory.iteratorSelfFieldId, "Self", factory.receiver.semanticType, factory.source)
		End If
		For Local parameter:TCompilerIrParameter = EachIn factory.parameters
			If parameter.passingMode = PARAMETER_PASS_VAR Then
				AddUnsupported("BMXC1250", TBccMessages.IrLoweringYieldingRoutineCannotRetainVarParameters(), symbol.declaration)
				Continue
			End If
			Local retainedParameterType:String = parameter.semanticType
			If parameter.isStaticArray Then retainedParameterType = parameter.staticArrayElementType + " Ptr"
			AppendIteratorField(stateClass, parameter.symbolId, parameter.name, retainedParameterType, factory.source)
		Next
		CollectIteratorStateFields(factory.body, stateClass, factory)
		Local nextState:Int = 1
		AssignIteratorResumeStates(factory.body, nextState)

		Local moveNext:TCompilerIrFunction = NewIteratorMethod(stateClass, "MoveNext", "Int", factory)
		moveNext.isIteratorMoveNext = True
		moveNext.iteratorElementType = factory.iteratorElementType
		moveNext.iteratorFactoryFunctionId = factory.functionId
		moveNext.body = factory.body
		factory.iteratorMoveNextFunctionId = moveNext.functionId

		Local current:TCompilerIrFunction = NewIteratorMethod(stateClass, "Current", factory.iteratorElementType, factory)
		current.isIteratorCurrent = True
		current.iteratorElementType = factory.iteratorElementType
		current.iteratorFactoryFunctionId = factory.functionId
		factory.iteratorCurrentFunctionId = current.functionId

		Local closeMethod:TCompilerIrFunction = NewIteratorMethod(stateClass, "Close", "Void", factory)
		closeMethod.isIteratorClose = True
		closeMethod.iteratorElementType = factory.iteratorElementType
		closeMethod.iteratorFactoryFunctionId = factory.functionId
		factory.iteratorCloseFunctionId = closeMethod.functionId

		factory.body = New TCompilerIrBlock
		factory.body.source = factory.source
		BuildIteratorInterfaceTables(symbol, stateClass, factory, moveNext, current, closeMethod)
	End Method

	Method AppendIteratorField(stateClass:TCompilerIrClass, iteratorFieldId:String, iteratorFieldName:String, iteratorFieldType:String, iteratorFieldSource:TCompilerSourceLocation)
		If Not stateClass Then Return
		If Not iteratorFieldId.length Then Return
		For Local existing:TCompilerIrClassField = EachIn stateClass.fields
			If existing.fieldId = iteratorFieldId Then Return
		Next
		Local stateField:TCompilerIrClassField = New TCompilerIrClassField
		stateField.fieldId = iteratorFieldId
		stateField.declaringClassId = stateClass.classId
		stateField.name = iteratorFieldName
		stateField.semanticType = iteratorFieldType
		stateField.visibility = VISIBILITY_PRIVATE
		stateField.source = iteratorFieldSource
		stateClass.fields :+ [stateField]
		stateClass.declaredFieldCount :+ 1
	End Method

	Method AppendIteratorStaticArrayField(stateClass:TCompilerIrClass, variable:TCompilerIrVariableDeclaration)
		If Not stateClass Or Not variable Or Not variable.isStaticArray Or Not variable.symbolId.length Then Return
		For Local existing:TCompilerIrClassField = EachIn stateClass.fields
			If existing.fieldId = variable.symbolId Then Return
		Next
		Local stateField:TCompilerIrClassField = New TCompilerIrClassField
		stateField.fieldId = variable.symbolId
		stateField.declaringClassId = stateClass.classId
		stateField.name = variable.name
		stateField.semanticType = variable.semanticType
		stateField.visibility = VISIBILITY_PRIVATE
		stateField.source = variable.source
		stateField.isStaticArray = True
		stateField.staticArrayElementType = variable.staticArrayElementType
		stateField.staticArrayStructId = variable.staticArrayStructId
		stateField.staticArrayImportedStructId = variable.staticArrayImportedStructId
		stateField.staticArrayLength = variable.staticArrayLength
		stateClass.fields :+ [stateField]
		stateClass.declaredFieldCount :+ 1
	End Method

	Method CollectIteratorStateFields(block:TCompilerIrBlock, stateClass:TCompilerIrClass, factory:TCompilerIrFunction)
		If Not block Then Return
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local variable:TCompilerIrVariableDeclaration = TCompilerIrVariableDeclaration(statement)
			If variable And variable.storage <> "global" And variable.storage <> "constant" Then
				If variable.isStaticArray Then
					AppendIteratorStaticArrayField(stateClass, variable)
				Else
					AppendIteratorField(stateClass, variable.symbolId, variable.name, variable.semanticType, variable.source)
				End If
			End If
			Local conditionalIf:TCompilerIrIf = TCompilerIrIf(statement)
			If conditionalIf Then
				CollectIteratorStateFields(conditionalIf.thenBody, stateClass, factory)
				For Local clause:TCompilerIrConditionalClause = EachIn conditionalIf.elseIfClauses
					CollectIteratorStateFields(clause.body, stateClass, factory)
				Next
				CollectIteratorStateFields(conditionalIf.elseBody, stateClass, factory)
			End If
			Local selected:TCompilerIrSelect = TCompilerIrSelect(statement)
			If selected Then
				For Local selectedCase:TCompilerIrSelectCase = EachIn selected.cases
					CollectIteratorStateFields(selectedCase.body, stateClass, factory)
				Next
				CollectIteratorStateFields(selected.defaultBody, stateClass, factory)
			End If
			Local whileStatement:TCompilerIrWhile = TCompilerIrWhile(statement)
			If whileStatement Then CollectIteratorStateFields(whileStatement.body, stateClass, factory)
			Local repeatStatement:TCompilerIrRepeat = TCompilerIrRepeat(statement)
			If repeatStatement Then CollectIteratorStateFields(repeatStatement.body, stateClass, factory)
			Local rangeStatement:TCompilerIrForRange = TCompilerIrForRange(statement)
			If rangeStatement Then
				If rangeStatement.declaresVariable Then AppendIteratorField(stateClass, rangeStatement.variableSymbolId, rangeStatement.variableName, rangeStatement.variableType, rangeStatement.source)
				CollectIteratorStateFields(rangeStatement.body, stateClass, factory)
			End If
			Local eachArray:TCompilerIrForEachArray = TCompilerIrForEachArray(statement)
			If eachArray Then
				If IteratorBlockContainsYield(eachArray.body) Then
					AppendIteratorField(stateClass, eachArray.collectionTemporaryId, "$EachCollection", eachArray.collection.semanticType, eachArray.source)
					AppendIteratorField(stateClass, eachArray.indexTemporaryId, "$EachIndex", "UInt", eachArray.source)
					AppendIteratorField(stateClass, eachArray.elementTemporaryId, "$EachElement", eachArray.elementType, eachArray.source)
					If eachArray.declaresVariable Then AppendIteratorField(stateClass, eachArray.variableSymbolId, eachArray.variableName, eachArray.variableType, eachArray.source)
				End If
				CollectIteratorStateFields(eachArray.body, stateClass, factory)
			End If
			Local eachString:TCompilerIrForEachString = TCompilerIrForEachString(statement)
			If eachString Then
				If IteratorBlockContainsYield(eachString.body) Then
					AppendIteratorField(stateClass, eachString.collectionTemporaryId, "$EachString", "String", eachString.source)
					AppendIteratorField(stateClass, eachString.indexTemporaryId, "$EachIndex", "UInt", eachString.source)
					AppendIteratorField(stateClass, eachString.elementTemporaryId, "$EachElement", "Int", eachString.source)
					If eachString.declaresVariable Then AppendIteratorField(stateClass, eachString.variableSymbolId, eachString.variableName, eachString.variableType, eachString.source)
				End If
				CollectIteratorStateFields(eachString.body, stateClass, factory)
			End If
			Local eachStatic:TCompilerIrForEachStaticArray = TCompilerIrForEachStaticArray(statement)
			If eachStatic Then
				If IteratorBlockContainsYield(eachStatic.body) Then
					AppendIteratorField(stateClass, eachStatic.collectionTemporaryId, "$EachStaticArray", eachStatic.elementType + " Ptr", eachStatic.source)
					AppendIteratorField(stateClass, eachStatic.indexTemporaryId, "$EachIndex", "UInt", eachStatic.source)
					AppendIteratorField(stateClass, eachStatic.elementTemporaryId, "$EachElement", eachStatic.elementType, eachStatic.source)
					If eachStatic.declaresVariable Then AppendIteratorField(stateClass, eachStatic.variableSymbolId, eachStatic.variableName, eachStatic.variableType, eachStatic.source)
				End If
				CollectIteratorStateFields(eachStatic.body, stateClass, factory)
			End If
			Local eachObject:TCompilerIrForEachObject = TCompilerIrForEachObject(statement)
			If eachObject Then
				If IteratorBlockContainsYield(eachObject.body) Then
					AppendIteratorField(stateClass, eachObject.collectionTemporaryId, "$EachCollection", eachObject.collectionType, eachObject.source)
					AppendIteratorField(stateClass, eachObject.iteratorTemporaryId, "$EachIterator", eachObject.iteratorType, eachObject.source)
					AppendIteratorField(stateClass, eachObject.elementTemporaryId, "$EachElement", eachObject.elementType, eachObject.source)
					If eachObject.declaresVariable Then AppendIteratorField(stateClass, eachObject.variableSymbolId, eachObject.variableName, eachObject.variableType, eachObject.source)
					If eachObject.iteratorCleanup And eachObject.iteratorCleanup.variable Then
						AppendIteratorField(stateClass, eachObject.iteratorCleanup.variable.symbolId, "$EachCloseable", eachObject.iteratorCleanup.variable.semanticType, eachObject.source)
						factory.iteratorOwnedResources :+ [eachObject.iteratorCleanup]
					End If
				End If
				CollectIteratorStateFields(eachObject.body, stateClass, factory)
			End If
			Local guarded:TCompilerIrTry = TCompilerIrTry(statement)
			If guarded Then
				Local guardedYield:Int = IteratorBlockContainsYield(guarded.body)
				For Local handler:TCompilerIrCatch = EachIn guarded.catches
					If IteratorBlockContainsYield(handler.body) Then guardedYield = True
				Next
				If IteratorBlockContainsYield(guarded.finallyBody) Then AddUnsupported("BMXC1252", TBccMessages.IrLoweringYieldInsideFinallyUnsupported(), Null)
				If guardedYield Then
					guarded.retainedInIterator = True
					If guarded.finallyBody Then
						guarded.iteratorExceptionFieldId = NewTemporaryId()
						guarded.iteratorFailedFieldId = NewTemporaryId()
						AppendIteratorField(stateClass, guarded.iteratorExceptionFieldId, "$TryException", "Object", guarded.source)
						AppendIteratorField(stateClass, guarded.iteratorFailedFieldId, "$TryFailed", "Int", guarded.source)
					End If
					For Local handler:TCompilerIrCatch = EachIn guarded.catches
						If IteratorBlockContainsYield(handler.body) Then AppendIteratorField(stateClass, handler.parameterSymbolId, handler.parameterName, handler.parameterType, handler.source)
					Next
				End If
				CollectIteratorStateFields(guarded.body, stateClass, factory)
				For Local handler:TCompilerIrCatch = EachIn guarded.catches
					CollectIteratorStateFields(handler.body, stateClass, factory)
				Next
				CollectIteratorStateFields(guarded.finallyBody, stateClass, factory)
			End If
			Local usingStatement:TCompilerIrUsing = TCompilerIrUsing(statement)
			If usingStatement Then
				If IteratorBlockContainsYield(usingStatement.body) Then
					usingStatement.retainedInIterator = True
					For Local resource:TCompilerIrUsingResource = EachIn usingStatement.resources
						If Not resource Or Not resource.variable Then Continue
						AppendIteratorField(stateClass, resource.variable.symbolId, resource.variable.name, resource.variable.semanticType, resource.variable.source)
						factory.iteratorOwnedResources :+ [resource]
					Next
				End If
				CollectIteratorStateFields(usingStatement.body, stateClass, factory)
			End If
		Next
	End Method

	Function IteratorBlockContainsYield:Int(block:TCompilerIrBlock)
		If Not block Then Return False
		For Local statement:TCompilerIrStatement = EachIn block.statements
			If TCompilerIrYield(statement) Then Return True
			Local conditionalIf:TCompilerIrIf = TCompilerIrIf(statement)
			If conditionalIf Then
				If IteratorBlockContainsYield(conditionalIf.thenBody) Or IteratorBlockContainsYield(conditionalIf.elseBody) Then Return True
				For Local clause:TCompilerIrConditionalClause = EachIn conditionalIf.elseIfClauses
					If IteratorBlockContainsYield(clause.body) Then Return True
				Next
			End If
			Local selected:TCompilerIrSelect = TCompilerIrSelect(statement)
			If selected Then
				For Local selectedCase:TCompilerIrSelectCase = EachIn selected.cases
					If IteratorBlockContainsYield(selectedCase.body) Then Return True
				Next
				If IteratorBlockContainsYield(selected.defaultBody) Then Return True
			End If
			If TCompilerIrWhile(statement) And IteratorBlockContainsYield(TCompilerIrWhile(statement).body) Then Return True
			If TCompilerIrRepeat(statement) And IteratorBlockContainsYield(TCompilerIrRepeat(statement).body) Then Return True
			If TCompilerIrForRange(statement) And IteratorBlockContainsYield(TCompilerIrForRange(statement).body) Then Return True
			If TCompilerIrForEachArray(statement) And IteratorBlockContainsYield(TCompilerIrForEachArray(statement).body) Then Return True
			If TCompilerIrForEachString(statement) And IteratorBlockContainsYield(TCompilerIrForEachString(statement).body) Then Return True
			If TCompilerIrForEachStaticArray(statement) And IteratorBlockContainsYield(TCompilerIrForEachStaticArray(statement).body) Then Return True
			If TCompilerIrForEachObject(statement) And IteratorBlockContainsYield(TCompilerIrForEachObject(statement).body) Then Return True
			Local guarded:TCompilerIrTry = TCompilerIrTry(statement)
			If guarded Then
				If IteratorBlockContainsYield(guarded.body) Or IteratorBlockContainsYield(guarded.finallyBody) Then Return True
				For Local handler:TCompilerIrCatch = EachIn guarded.catches
					If IteratorBlockContainsYield(handler.body) Then Return True
				Next
			End If
			If TCompilerIrUsing(statement) And IteratorBlockContainsYield(TCompilerIrUsing(statement).body) Then Return True
		Next
		Return False
	End Function

	Method AssignIteratorResumeStates(block:TCompilerIrBlock, nextState:Int Var)
		If Not block Then Return
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local yielded:TCompilerIrYield = TCompilerIrYield(statement)
			If yielded Then
				yielded.resumeState = nextState
				nextState :+ 1
			End If
			Local conditionalIf:TCompilerIrIf = TCompilerIrIf(statement)
			If conditionalIf Then
				AssignIteratorResumeStates(conditionalIf.thenBody, nextState)
				For Local clause:TCompilerIrConditionalClause = EachIn conditionalIf.elseIfClauses
					AssignIteratorResumeStates(clause.body, nextState)
				Next
				AssignIteratorResumeStates(conditionalIf.elseBody, nextState)
			End If
			Local selected:TCompilerIrSelect = TCompilerIrSelect(statement)
			If selected Then
				For Local selectedCase:TCompilerIrSelectCase = EachIn selected.cases
					AssignIteratorResumeStates(selectedCase.body, nextState)
				Next
				AssignIteratorResumeStates(selected.defaultBody, nextState)
			End If
			If TCompilerIrWhile(statement) Then AssignIteratorResumeStates(TCompilerIrWhile(statement).body, nextState)
			If TCompilerIrRepeat(statement) Then AssignIteratorResumeStates(TCompilerIrRepeat(statement).body, nextState)
			If TCompilerIrForRange(statement) Then AssignIteratorResumeStates(TCompilerIrForRange(statement).body, nextState)
			If TCompilerIrForEachArray(statement) Then AssignIteratorResumeStates(TCompilerIrForEachArray(statement).body, nextState)
			If TCompilerIrForEachString(statement) Then AssignIteratorResumeStates(TCompilerIrForEachString(statement).body, nextState)
			If TCompilerIrForEachStaticArray(statement) Then AssignIteratorResumeStates(TCompilerIrForEachStaticArray(statement).body, nextState)
			If TCompilerIrForEachObject(statement) Then AssignIteratorResumeStates(TCompilerIrForEachObject(statement).body, nextState)
			If TCompilerIrUsing(statement) Then AssignIteratorResumeStates(TCompilerIrUsing(statement).body, nextState)
			Local guarded:TCompilerIrTry = TCompilerIrTry(statement)
			If guarded Then
				AssignIteratorResumeStates(guarded.body, nextState)
				For Local handler:TCompilerIrCatch = EachIn guarded.catches
					AssignIteratorResumeStates(handler.body, nextState)
				Next
				AssignIteratorResumeStates(guarded.finallyBody, nextState)
			End If
		Next
	End Method

	Method NewIteratorMethod:TCompilerIrFunction(stateClass:TCompilerIrClass, name:String, returnType:String, factory:TCompilerIrFunction)
		Local routine:TCompilerIrFunction = New TCompilerIrFunction
		routine.functionId = "fn" + nextFunctionId
		nextFunctionId :+ 1
		routine.name = name
		routine.debugName = factory.debugName + "." + name
		routine.abiName = "bmx_iterator_" + routine.functionId + "_" + name.ToLower()
		routine.returnType = returnType
		routine.isMethod = True
		routine.ownerClassId = stateClass.classId
		routine.visibility = VISIBILITY_PRIVATE
		routine.source = factory.source
		routine.iteratorStateClassId = stateClass.classId
		routine.receiver = New TCompilerIrParameter
		routine.receiver.symbolId = routine.functionId + "_self"
		routine.receiver.name = "self"
		routine.receiver.semanticType = stateClass.semanticType
		result.functions :+ [routine]
		Return routine
	End Method

	Method BuildIteratorInterfaceTables(symbol:TSymbol, stateClass:TCompilerIrClass, factory:TCompilerIrFunction, moveNext:TCompilerIrFunction, current:TCompilerIrFunction, closeMethod:TCompilerIrFunction)
		Local interfaces:TCompilerIrInterface[]
		Local seen:TMap = New TMap
		Local direct:TCompilerIrInterface = InterfaceForType(symbol.declaredType)
		AppendIteratorInterfaceClosure(direct, interfaces, seen)
		Local closeInterface:TCompilerIrInterface = EnsureImportedRuntimeInterface("brl_blitz_ICloseable")
		AppendIteratorInterfaceClosure(closeInterface, interfaces, seen)
		For Local irInterface:TCompilerIrInterface = EachIn interfaces
			stateClass.declaredInterfaceIds :+ [irInterface.interfaceId]
			Local implementation:TCompilerIrInterfaceImplementation = New TCompilerIrInterfaceImplementation
			implementation.interfaceId = irInterface.interfaceId
			implementation.slots = New TCompilerIrInterfaceImplementationSlot[irInterface.methods.length]
			For Local index:Int = 0 Until irInterface.methods.length
				Local target:TCompilerIrFunction
				Select irInterface.methods[index].name.ToLower()
					Case "movenext"
						target = moveNext
					Case "current"
						target = current
					Case "close"
						target = closeMethod
				End Select
				If Not target Then
					AddUnsupported("BMXC1253", TBccMessages.IrLoweringIteratorInterfaceMethodImplementationMissing(irInterface.methods[index].name), symbol.declaration)
					Continue
				End If
				Local slot:TCompilerIrInterfaceImplementationSlot = New TCompilerIrInterfaceImplementationSlot
				slot.interfaceSlotId = irInterface.methods[index].slotId
				slot.functionId = target.functionId
				slot.receiverClassId = stateClass.classId
				implementation.slots[index] = slot
			Next
			stateClass.interfaceImplementations :+ [implementation]
		Next
	End Method

	Method AppendIteratorInterfaceClosure(irInterface:TCompilerIrInterface, interfaces:TCompilerIrInterface[] Var, seen:TMap)
		If Not irInterface Or seen.Contains(irInterface.interfaceId) Then Return
		For Local parentId:String = EachIn irInterface.baseInterfaceIds
			AppendIteratorInterfaceClosure(InterfaceById(parentId), interfaces, seen)
		Next
		seen.Insert(irInterface.interfaceId, irInterface)
		interfaces :+ [irInterface]
	End Method

	Method PrependCaptureEnvironment(routine:TCompilerIrFunction, plan:TCompilerClosureCapturePlan)
		If Not routine Or Not routine.body Or Not plan Or Not plan.environmentClass Then Return
		Local environmentVariable:TCompilerIrVariableDeclaration = New TCompilerIrVariableDeclaration
		environmentVariable.kind = IR_STATEMENT_VARIABLE
		environmentVariable.source = routine.source
		environmentVariable.symbolId = plan.environmentSymbolId
		environmentVariable.name = "$closureEnvironment"
		environmentVariable.semanticType = plan.environmentClass.semanticType
		environmentVariable.storage = "capture-environment"
		environmentVariable.hasExplicitInitializer = True
		Local allocation:TCompilerIrObjectNew = New TCompilerIrObjectNew
		allocation.kind = IR_EXPRESSION_OBJECT_NEW
		allocation.semanticType = plan.environmentClass.semanticType
		allocation.source = routine.source
		allocation.classId = plan.environmentClass.classId
		environmentVariable.initializer = allocation
		Local prefix:TCompilerIrStatement[] = [environmentVariable]
		If plan.parentPlan Then
			If Not plan.parentField Or Not currentIncomingClosureCapturePlan Then
				AddUnsupported("BMXC1249", TBccMessages.IrLoweringNestedClosureActiveParentEnvironmentMissing(), plan.ownerSymbol.declaration)
			Else
				Local parentAssignment:TCompilerIrAssignment = New TCompilerIrAssignment
				parentAssignment.kind = IR_STATEMENT_ASSIGNMENT
				parentAssignment.source = routine.source
				parentAssignment.target = CaptureParentFieldAccess(plan, CaptureEnvironmentReference(plan, parentAssignment.source), parentAssignment.source)
				parentAssignment.value = CaptureEnvironmentReference(plan.parentPlan, parentAssignment.source)
				prefix :+ [parentAssignment]
			End If
		End If
		If plan.capturesSelf Then
			If Not currentReceiver Or Not plan.selfField Then
				AddUnsupported("BMXC1249", TBccMessages.IrLoweringCapturingClosureActiveInstanceReceiverMissing(), plan.ownerSymbol.declaration)
			Else
				Local selfAssignment:TCompilerIrAssignment = New TCompilerIrAssignment
				selfAssignment.kind = IR_STATEMENT_ASSIGNMENT
				selfAssignment.source = routine.source
				selfAssignment.target = CaptureSelfFieldAccess(plan, selfAssignment.source)
				Local selfReference:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
				selfReference.kind = IR_EXPRESSION_SYMBOL
				selfReference.semanticType = TypeName(plan.selfType)
				selfReference.source = routine.source
				selfReference.symbolId = currentReceiver.symbolId
				selfReference.name = currentReceiver.name
				selfAssignment.value = selfReference
				prefix :+ [selfAssignment]
			End If
		End If

		For Local captured:TSymbol = EachIn plan.captures
			Local assignment:TCompilerIrAssignment = New TCompilerIrAssignment
			assignment.kind = IR_STATEMENT_ASSIGNMENT
			assignment.source = SourceOf(captured.declaration)
			assignment.target = CaptureFieldAccess(plan, captured, captured.declaredType, assignment.source)
			If captured.kind = SYMBOL_PARAMETER Then
				Local parameterReference:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
				parameterReference.kind = IR_EXPRESSION_SYMBOL
				parameterReference.semanticType = TypeName(captured.declaredType)
				parameterReference.source = assignment.source
				parameterReference.symbolId = SymbolId(captured)
				parameterReference.name = captured.name
				assignment.value = parameterReference
			Else
				assignment.value = CaptureDefaultValue(captured.declaredType, assignment.source, captured.declaration)
			End If
			prefix :+ [assignment]
		Next
		routine.body.statements = prefix + routine.body.statements
	End Method

	Method PrependIterationCaptureEnvironment(body:TCompilerIrBlock, plan:TCompilerClosureCapturePlan, headerSymbol:TSymbol = Null, headerValue:TCompilerIrExpression = Null)
		If Not body Or Not plan Or Not plan.iterationScoped Or Not plan.environmentClass Then Return
		PrependActivationCaptureEnvironment(body, plan, headerSymbol, headerValue, "capture-environment-iteration", "loop")
	End Method

	Method PrependCatchCaptureEnvironment(body:TCompilerIrBlock, plan:TCompilerClosureCapturePlan, parameterSymbol:TSymbol, parameterValue:TCompilerIrExpression)
		If Not body Or Not plan Or Not plan.catchScoped Or Not plan.environmentClass Then Return
		PrependActivationCaptureEnvironment(body, plan, parameterSymbol, parameterValue, "capture-environment-catch", "Catch")
	End Method

	Method PrependActivationCaptureEnvironment(body:TCompilerIrBlock, plan:TCompilerClosureCapturePlan, headerSymbol:TSymbol, headerValue:TCompilerIrExpression, storage:String, activationName:String)
		If Not body Or Not plan Or Not plan.activationScoped Or Not plan.environmentClass Then Return
		Local source:TCompilerSourceLocation = SourceOf(plan.storageScope.syntax)
		Local environmentVariable:TCompilerIrVariableDeclaration = New TCompilerIrVariableDeclaration
		environmentVariable.kind = IR_STATEMENT_VARIABLE
		environmentVariable.source = source
		environmentVariable.symbolId = plan.environmentSymbolId
		environmentVariable.name = "$closureEnvironment"
		environmentVariable.semanticType = plan.environmentClass.semanticType
		environmentVariable.storage = storage
		environmentVariable.hasExplicitInitializer = True
		Local allocation:TCompilerIrObjectNew = New TCompilerIrObjectNew
		allocation.kind = IR_EXPRESSION_OBJECT_NEW
		allocation.semanticType = plan.environmentClass.semanticType
		allocation.source = source
		allocation.classId = plan.environmentClass.classId
		environmentVariable.initializer = allocation
		Local prefix:TCompilerIrStatement[] = [environmentVariable]
		If plan.parentPlan Then
			Local environmentReference:TCompilerIrExpression = CaptureEnvironmentReference(plan, source)
			Local parentReference:TCompilerIrExpression = CaptureEnvironmentReference(plan.parentPlan, source)
			If Not plan.parentField Or Not environmentReference Or Not parentReference Then
				AddUnsupported("BMXC1249", TBccMessages.IrLoweringClosureEnvironmentActiveParentEnvironment(activationName), plan.storageScope.syntax)
			Else
				Local parentAssignment:TCompilerIrAssignment = New TCompilerIrAssignment
				parentAssignment.kind = IR_STATEMENT_ASSIGNMENT
				parentAssignment.source = source
				parentAssignment.target = CaptureParentFieldAccess(plan, environmentReference, source)
				parentAssignment.value = parentReference
				prefix :+ [parentAssignment]
			End If
		End If
		For Local captured:TSymbol = EachIn plan.captures
			Local assignment:TCompilerIrAssignment = New TCompilerIrAssignment
			assignment.kind = IR_STATEMENT_ASSIGNMENT
			assignment.source = SourceOf(captured.declaration)
			assignment.target = CaptureFieldAccess(plan, captured, captured.declaredType, assignment.source)
			If captured = headerSymbol And headerValue Then assignment.value = headerValue Else assignment.value = CaptureDefaultValue(captured.declaredType, assignment.source, captured.declaration)
			prefix :+ [assignment]
		Next
		body.statements = prefix + body.statements
	End Method

	Method DirectSymbolReference:TCompilerIrSymbolReference(symbol:TSymbol, source:TCompilerSourceLocation)
		If Not symbol Then Return Null
		Local reference:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
		reference.kind = IR_EXPRESSION_SYMBOL
		reference.source = source
		reference.semanticType = TypeName(symbol.declaredType)
		reference.symbolId = SymbolId(symbol)
		reference.name = symbol.name
		Return reference
	End Method

	Method CaptureDefaultValue:TCompilerIrExpression(semanticType:TSemanticType, source:TCompilerSourceLocation, syntax:TSyntaxNode)
		Local callableType:TCallableSemanticType = TCallableSemanticType(semanticType)
		If callableType Then Return CallableDefault(callableType, source)
		If TClosureSemanticType(semanticType) Then Return ManagedDefault(TypeName(semanticType), IR_MANAGED_REFERENCE_CLOSURE, source)
		If StructForType(semanticType) Or ImportedStructForType(semanticType) Then Return StructDefault(semanticType, source, syntax)
		If IsStringType(semanticType) Then Return ManagedDefault("String", IR_MANAGED_REFERENCE_STRING, source)
		If IsArrayType(semanticType) Then Return ManagedDefault(TypeName(semanticType), IR_MANAGED_REFERENCE_ARRAY, source)
		If IsObjectReferenceType(semanticType) Then Return ManagedDefault(TypeName(semanticType), IR_MANAGED_REFERENCE_OBJECT, source)
		If EnumForType(semanticType) Then Return EnumDefault(semanticType, source)
		Return ScalarDefault(TypeName(semanticType), source)
	End Method

	Method RegisterAllTypeStaticSymbols()
		Local ownerSymbols:TSymbol[] = classSymbols + structSymbols
		For Local symbol:TSymbol = EachIn ownerSymbols
			If Not symbol Then Continue
			Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(symbol.declaration)
			If Not declaration Or Not declaration.body Then Continue
			Local body:TBoundBlockStatement = TBoundBlockStatement(analysis.model.BoundStatement(declaration.body))
			If body Then RegisterTypeStaticSymbols(body)
		Next
	End Method

	Method LowerExternalConstants(body:TCompilerIrBlock)
		If Not body Or Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return
		For Local symbol:TSymbol = EachIn analysis.model.globalScope.declaredSymbols
			If Not symbol Or symbol.kind <> SYMBOL_CONST Or Not symbol.isExternal Then Continue
			Local constantValue:TConstantValue = analysis.model.SymbolConstantValue(symbol)
			If Not constantValue Then
				AddUnsupported("BMXC1102", TBccMessages.IrLoweringExternConstCompileTimeValueMissing(symbol.name), symbol.declaration)
				Continue
			End If
			Local declaration:TCompilerIrVariableDeclaration = New TCompilerIrVariableDeclaration
			declaration.kind = IR_STATEMENT_VARIABLE
			declaration.source = SourceOf(symbol.declaration)
			declaration.symbolId = RegisterSymbol(symbol, "g")
			declaration.name = symbol.name
			declaration.semanticType = TypeName(symbol.declaredType)
			declaration.storage = "constant"
			declaration.visibility = symbol.visibility
			declaration.isReadOnly = True
			declaration.metadata = MetadataOf(symbol)
			declaration.initializer = LowerConstantDefault(constantValue, symbol.declaredType, symbol, symbol.declaration)
			If options And options.debugInstrumentation Then declaration.debugConstantStringLiteralId = RegisterStringValue(DebugConstantText(constantValue), declaration.source).literalId
			body.statements :+ [declaration]
		Next
	End Method

	Method LowerTypeStaticDeclarations(globalBody:TCompilerIrBlock)
		If Not globalBody Or Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return
		Local bodies:TBoundBlockStatement[] = New TBoundBlockStatement[0]
		Local ownerSymbols:TSymbol[] = classSymbols + structSymbols
		For Local symbol:TSymbol = EachIn ownerSymbols
			If Not symbol Then Continue
			Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(symbol.declaration)
			If Not declaration Or Not declaration.body Then Continue
			Local body:TBoundBlockStatement = TBoundBlockStatement(analysis.model.BoundStatement(declaration.body))
			If body Then bodies :+ [body]
		Next
		' Register the complete owner-static set before lowering any initializer,
		' so deterministic forward and sibling references never depend on source
		' traversal having already emitted storage.
		For Local body:TBoundBlockStatement = EachIn bodies
			RegisterTypeStaticSymbols(body)
		Next
		Local typeStaticStatements:TCompilerIrStatement[] = New TCompilerIrStatement[0]
		For Local body:TBoundBlockStatement = EachIn bodies
			typeStaticStatements :+ LowerTypeStaticStatements(body)
		Next
		' Production initialization establishes Type/Struct-owned static state
		' before evaluating module Globals. Module initializers may call Type
		' methods whose implementation depends on that static state (Reflection's
		' intrinsic TTypeId construction is the canonical example).
		globalBody.statements = typeStaticStatements + globalBody.statements
	End Method

	Method RegisterTypeStaticSymbols(body:TBoundBlockStatement)
		If Not body Then Return
		For Local statement:TBoundStatement = EachIn body.statements
			Local variables:TBoundVariableDeclarationStatement = TBoundVariableDeclarationStatement(statement)
			If Not variables Then Continue
			For Local variable:TBoundVariable = EachIn variables.variables
				If variable And variable.symbol And (variable.symbol.kind = SYMBOL_GLOBAL Or variable.symbol.kind = SYMBOL_CONST) And Not GenericStaticMemberSymbol(variable.symbol) Then RegisterSymbol(variable.symbol, "g")
			Next
		Next
	End Method

	Method LowerTypeStaticStatements:TCompilerIrStatement[](body:TBoundBlockStatement)
		Local lowered:TCompilerIrStatement[] = New TCompilerIrStatement[0]
		If Not body Then Return lowered
		For Local statement:TBoundStatement = EachIn body.statements
			Local variables:TBoundVariableDeclarationStatement = TBoundVariableDeclarationStatement(statement)
			If Not variables Then Continue
			Local coverageMarked:Int
			For Local variable:TBoundVariable = EachIn variables.variables
				If Not variable Or Not variable.symbol Or (variable.symbol.kind <> SYMBOL_GLOBAL And variable.symbol.kind <> SYMBOL_CONST) Then Continue
				If GenericStaticMemberSymbol(variable.symbol) Then Continue
				Local single:TBoundVariableDeclarationStatement = New TBoundVariableDeclarationStatement
				single.boundKind = BOUND_STATEMENT_VARIABLE_DECLARATION
				single.syntax = variables.syntax
				single.variables = [variable]
				Local irStatement:TCompilerIrStatement = LowerStatement(single)
				If irStatement Then
					If Not coverageMarked Then
						MarkCoveragePoint(irStatement, variables.syntax)
						coverageMarked = irStatement.coveragePoint
					End If
					lowered :+ [irStatement]
				End If
			Next
		Next
		Return lowered
	End Method

	Function GenericStaticMemberSymbol:Int(symbol:TSymbol)
		If Not symbol Or symbol.kind <> SYMBOL_GLOBAL Then Return False
		Local scope:TScope = symbol.containingScope
		While scope
			Local owner:TSymbol = scope.owner
			If owner And (owner.kind = SYMBOL_TYPE Or owner.kind = SYMBOL_STRUCT) Then
				If owner.genericArity > 0 Then Return True
				Local declaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(owner.declaration)
				If declaration And declaration.header And declaration.header.genericParameters.length Then Return True
			End If
			scope = scope.parent
		Wend
		Return False
	End Function

	Method BuildDebugScope(routine:TCompilerIrFunction)
		If Not routine Or Not routine.debugInstrumentation Or routine.suppressDebugInfo Then Return
		Local scope:TCompilerIrDebugScope = New TCompilerIrDebugScope
		scope.scopeKind = IR_DEBUG_SCOPE_FUNCTION
		scope.name = routine.debugName
		If Not scope.name.length Then scope.name = routine.name
		If routine.isGlobalEntry Then scope.name = StripDirAndExtension(result.path)
		If routine.source Then scope.sourceId = routine.source.debugSourceId
		If routine.receiver Then scope.variables :+ [DebugVariable(routine.receiver, True)]
		For Local index:Int = 0 Until routine.parameters.length
			' The erased environment is an implementation parameter. Captured
			' source variables are published separately with their true addresses.
			If routine.isClosureInvoke And index = 0 Then Continue
			scope.variables :+ [DebugVariable(routine.parameters[index], False)]
		Next
		AppendBlockDebugVariables(scope, routine.body)
		AppendClosureDebugVariables(scope, routine)
		routine.debugScope = scope
		If routine.body Then routine.body.debugScope = scope
		BuildNestedDebugScopes(routine.body)
	End Method

	Method AppendClosureDebugVariables(scope:TCompilerIrDebugScope, routine:TCompilerIrFunction)
		If Not scope Or Not routine Or Not routine.isClosureInvoke Or Not currentRoutineSymbol Then Return
		Local literal:TFunctionLiteralExpressionSyntax = TFunctionLiteralExpressionSyntax(currentRoutineSymbol.declaration)
		Local bound:TBoundFunctionLiteralExpression
		If literal Then bound = TBoundFunctionLiteralExpression(analysis.model.BoundExpression(literal))
		If Not bound Then Return
		If bound.capturesSelf Then
			Local selfPlan:TCompilerClosureCapturePlan = CaptureSelfPlan(currentIncomingClosureCapturePlan)
			Local selfAddress:TCompilerIrExpression = CaptureSelfFieldAccess(selfPlan, routine.source)
			If selfAddress Then
				Local selfVariable:TCompilerIrDebugVariable = New TCompilerIrDebugVariable
				selfVariable.name = "Self"
				selfVariable.semanticType = TypeName(bound.capturedSelfType)
				PopulateDebugVariableShape(selfVariable, bound.capturedSelfType)
				selfVariable.isReceiver = True
				selfVariable.address = selfAddress
				scope.variables :+ [selfVariable]
			End If
		End If
		For Local captured:TSymbol = EachIn bound.captures
			Local plan:TCompilerClosureCapturePlan = CaptureSymbolPlan(currentIncomingClosureCapturePlan, captured)
			Local captureAddress:TCompilerIrExpression = CaptureFieldAccess(plan, captured, captured.declaredType, SourceOf(captured.declaration))
			If Not captureAddress Then Continue
			Local variable:TCompilerIrDebugVariable = New TCompilerIrDebugVariable
			variable.symbolId = SymbolId(captured)
			variable.name = captured.name
			variable.semanticType = TypeName(captured.declaredType)
			PopulateDebugVariableShape(variable, captured.declaredType)
			variable.address = captureAddress
			scope.variables :+ [variable]
		Next
	End Method

	Method BuildNestedDebugScopes(block:TCompilerIrBlock)
		If Not block Then Return
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local conditionalIf:TCompilerIrIf = TCompilerIrIf(statement)
			If conditionalIf Then
				BuildLocalDebugScope(conditionalIf.thenBody)
				For Local clause:TCompilerIrConditionalClause = EachIn conditionalIf.elseIfClauses
					If clause Then BuildLocalDebugScope(clause.body)
				Next
				BuildLocalDebugScope(conditionalIf.elseBody)
				Continue
			End If
			Local whileStatement:TCompilerIrWhile = TCompilerIrWhile(statement)
			If whileStatement Then
				BuildLocalDebugScope(whileStatement.body)
				Continue
			End If
			Local repeatStatement:TCompilerIrRepeat = TCompilerIrRepeat(statement)
			If repeatStatement Then
				BuildLocalDebugScope(repeatStatement.body)
				Continue
			End If
			Local forStatement:TCompilerIrForRange = TCompilerIrForRange(statement)
			If forStatement Then
				Local loopVariable:TCompilerIrDebugVariable
				If forStatement.declaresVariable Then loopVariable = LoopDebugVariable(forStatement.variableSymbolId, forStatement.variableName, forStatement.variableType)
				BuildLocalDebugScope(forStatement.body, loopVariable)
				Continue
			End If
			Local arrayEach:TCompilerIrForEachArray = TCompilerIrForEachArray(statement)
			If arrayEach Then
				Local loopVariable:TCompilerIrDebugVariable
				If arrayEach.declaresVariable And Not arrayEach.variableName.StartsWith("$deconstruct") Then loopVariable = LoopDebugVariable(arrayEach.variableSymbolId, arrayEach.variableName, arrayEach.variableType)
				BuildLocalDebugScope(arrayEach.body, loopVariable)
				Continue
			End If
			Local stringEach:TCompilerIrForEachString = TCompilerIrForEachString(statement)
			If stringEach Then
				Local loopVariable:TCompilerIrDebugVariable
				If stringEach.declaresVariable And Not stringEach.variableName.StartsWith("$deconstruct") Then loopVariable = LoopDebugVariable(stringEach.variableSymbolId, stringEach.variableName, stringEach.variableType)
				BuildLocalDebugScope(stringEach.body, loopVariable)
				Continue
			End If
			Local staticEach:TCompilerIrForEachStaticArray = TCompilerIrForEachStaticArray(statement)
			If staticEach Then
				Local loopVariable:TCompilerIrDebugVariable
				If staticEach.declaresVariable And Not staticEach.variableName.StartsWith("$deconstruct") Then loopVariable = LoopDebugVariable(staticEach.variableSymbolId, staticEach.variableName, staticEach.variableType)
				BuildLocalDebugScope(staticEach.body, loopVariable)
				Continue
			End If
			Local objectEach:TCompilerIrForEachObject = TCompilerIrForEachObject(statement)
			If objectEach Then
				Local loopVariable:TCompilerIrDebugVariable
				If objectEach.declaresVariable And Not objectEach.variableName.StartsWith("$deconstruct") Then loopVariable = LoopDebugVariable(objectEach.variableSymbolId, objectEach.variableName, objectEach.variableType)
				BuildLocalDebugScope(objectEach.body, loopVariable)
			End If
		Next
	End Method

	Method BuildLocalDebugScope(block:TCompilerIrBlock, leadingVariable:TCompilerIrDebugVariable = Null)
		If Not block Then Return
		Local scope:TCompilerIrDebugScope = New TCompilerIrDebugScope
		scope.scopeKind = IR_DEBUG_SCOPE_LOCAL_BLOCK
		If block.source Then scope.sourceId = block.source.debugSourceId
		If leadingVariable Then scope.variables :+ [leadingVariable]
		AppendBlockDebugVariables(scope, block)
		block.debugScope = scope
		BuildNestedDebugScopes(block)
	End Method

	Method AppendBlockDebugVariables(scope:TCompilerIrDebugScope, block:TCompilerIrBlock)
		If Not scope Or Not block Then Return
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local declaration:TCompilerIrVariableDeclaration = TCompilerIrVariableDeclaration(statement)
			If declaration And declaration.storage = "constant" Then scope.variables :+ [ConstantDebugVariable(declaration)]
		Next
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local declaration:TCompilerIrVariableDeclaration = TCompilerIrVariableDeclaration(statement)
			If declaration And declaration.storage = "global" Then scope.variables :+ [GlobalDebugVariable(declaration)]
		Next
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local declaration:TCompilerIrVariableDeclaration = TCompilerIrVariableDeclaration(statement)
			If declaration And declaration.storage = "local" Then scope.variables :+ [LocalDebugVariable(declaration)]
		Next
	End Method

	Method ConstantDebugVariable:TCompilerIrDebugVariable(declaration:TCompilerIrVariableDeclaration)
		Local variable:TCompilerIrDebugVariable = LocalDebugVariable(declaration)
		variable.declarationKind = IR_DEBUG_DECL_CONSTANT
		variable.constantStringLiteralId = declaration.debugConstantStringLiteralId
		Return variable
	End Method

	Method GlobalDebugVariable:TCompilerIrDebugVariable(declaration:TCompilerIrVariableDeclaration)
		Local variable:TCompilerIrDebugVariable = LocalDebugVariable(declaration)
		variable.declarationKind = IR_DEBUG_DECL_GLOBAL
		Return variable
	End Method

	Method LocalDebugVariable:TCompilerIrDebugVariable(declaration:TCompilerIrVariableDeclaration)
		Local variable:TCompilerIrDebugVariable = New TCompilerIrDebugVariable
		variable.symbolId = declaration.symbolId
		variable.name = declaration.name
		variable.semanticType = declaration.semanticType
		variable.callableReturnType = declaration.callableReturnType
		variable.callableParameters = declaration.callableParameters
		variable.callableCallingConvention = declaration.callableCallingConvention
		variable.arrayCallableReturnType = declaration.arrayCallableReturnType
		variable.arrayCallableParameters = declaration.arrayCallableParameters
		variable.arrayCallableCallingConvention = declaration.arrayCallableCallingConvention
		variable.arrayCallableRank = declaration.arrayCallableRank
		Return variable
	End Method

	Method LoopDebugVariable:TCompilerIrDebugVariable(symbolId:String, name:String, semanticType:String)
		Local variable:TCompilerIrDebugVariable = New TCompilerIrDebugVariable
		variable.symbolId = symbolId
		variable.name = name
		variable.semanticType = semanticType
		Return variable
	End Method

	Method DebugVariable:TCompilerIrDebugVariable(parameter:TCompilerIrParameter, isReceiver:Int)
		Local variable:TCompilerIrDebugVariable = New TCompilerIrDebugVariable
		variable.symbolId = parameter.symbolId
		variable.name = parameter.name
		If isReceiver Then variable.name = "Self"
		variable.semanticType = parameter.semanticType
		variable.callableReturnType = parameter.callableReturnType
		variable.callableParameters = parameter.callableParameters
		variable.callableCallingConvention = parameter.callableCallingConvention
		variable.passingMode = parameter.passingMode
		' Struct receivers use a pointer in the C calling convention, but the
		' debugger declaration describes the pointed-to value as Self.
		If isReceiver Then variable.passingMode = PARAMETER_PASS_VALUE
		variable.isReceiver = isReceiver
		Return variable
	End Method

	Method PopulateDebugVariableShape(variable:TCompilerIrDebugVariable, semanticType:TSemanticType)
		If Not variable Or Not semanticType Then Return
		Local callable:TCallableSemanticType = TCallableSemanticType(semanticType)
		If callable Then
			variable.callableReturnType = TypeName(callable.returnType)
			variable.callableParameters = CallableParameters(callable)
			variable.callableCallingConvention = callable.callingConvention
			Return
		End If
		Local arrayType:TArraySemanticType = TArraySemanticType(semanticType)
		If Not arrayType Then Return
		Local elementCallable:TCallableSemanticType = TCallableSemanticType(arrayType.elementType)
		If Not elementCallable Then Return
		variable.arrayCallableReturnType = TypeName(elementCallable.returnType)
		variable.arrayCallableParameters = CallableParameters(elementCallable)
		variable.arrayCallableCallingConvention = elementCallable.callingConvention
		variable.arrayCallableRank = arrayType.rank
	End Method

	Function StripDirAndExtension:String(path:String)
		path = path.Replace("\", "/")
		Local slash:Int = path.FindLast("/")
		If slash >= 0 Then path = path[slash + 1..]
		Local dot:Int = path.FindLast(".")
		If dot > 0 Then path = path[..dot]
		Return path
	End Function

	Method LowerFieldInitializers()
		If Not analysis Or Not analysis.model Or Not analysis.model.globalScope Then Return
		For Local symbol:TSymbol = EachIn classSymbols
			Local owner:TCompilerIrClass = TCompilerIrClass(classesBySymbol.ValueForKey(symbol))
			If Not owner Or Not symbol.memberScope Then Continue
			currentReceiver = New TCompilerIrParameter
			currentReceiver.symbolId = "self"
			currentReceiver.name = "self"
			currentReceiver.semanticType = owner.semanticType
			currentClass = owner
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If Not member Or member.kind <> SYMBOL_FIELD Then Continue
				Local irField:TCompilerIrClassField = TCompilerIrClassField(fieldsBySymbol.ValueForKey(member))
				Local declarator:TVariableDeclaratorSyntax = TVariableDeclaratorSyntax(member.declaration)
				If irField And declarator And declarator.initializer Then
					If irField.isStaticArray Then
						AddUnsupported("BMXC1019", TBccMessages.IrLoweringStaticArrayTypeFieldRequiresDefaultInitialization(), declarator.initializer)
						Continue
					End If
					Local boundVariable:TBoundVariable = BoundVariableForSymbol(member)
					Local boundInitializer:TBoundExpression
					If boundVariable Then boundInitializer = boundVariable.initializer Else boundInitializer = analysis.model.BoundExpression(declarator.initializer)
					If boundInitializer Then
						irField.initializer = LowerExpression(boundInitializer)
					Else
						AddUnsupported("BMXC1145", TBccMessages.IrLoweringTypeFieldInitializerExpressionMissing(), declarator.initializer)
					End If
				Else If irField And declarator And declarator.arrayDimensions.length Then
					irField.initializer = LowerFieldArrayAllocation(member, declarator)
				Else If irField And TCallableSemanticType(member.declaredType) Then
					irField.initializer = CallableDefault(TCallableSemanticType(member.declaredType), irField.source)
				End If
			Next
			currentReceiver = Null
			currentClass = Null
		Next
		For Local symbol:TSymbol = EachIn analysis.model.globalScope.declaredSymbols
			Local ownerStruct:TCompilerIrStruct = TCompilerIrStruct(structsBySymbol.ValueForKey(symbol))
			If Not ownerStruct Or Not symbol.memberScope Then Continue
			currentReceiver = New TCompilerIrParameter
			currentReceiver.symbolId = "self"
			currentReceiver.name = "self"
			currentReceiver.semanticType = ownerStruct.semanticType
			currentReceiver.passingMode = PARAMETER_PASS_VAR
			currentStruct = ownerStruct
			For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
				If Not member Or member.kind <> SYMBOL_FIELD Then Continue
				Local irField:TCompilerIrStructField = TCompilerIrStructField(structFieldsBySymbol.ValueForKey(member))
				Local declarator:TVariableDeclaratorSyntax = TVariableDeclaratorSyntax(member.declaration)
				If irField And declarator And declarator.initializer Then
					If irField.isStaticArray Then
						AddUnsupported("BMXC1019", TBccMessages.IrLoweringStaticArrayStructFieldRequiresDefaultInitialization(), declarator.initializer)
						Continue
					End If
					Local boundVariable:TBoundVariable = BoundVariableForSymbol(member)
					Local boundInitializer:TBoundExpression
					If boundVariable Then boundInitializer = boundVariable.initializer Else boundInitializer = analysis.model.BoundExpression(declarator.initializer)
					If boundInitializer Then
						irField.initializer = LowerExpression(boundInitializer)
					Else
						AddUnsupported("BMXC1194", TBccMessages.IrLoweringStructFieldInitializerExpressionMissing(), declarator.initializer)
					End If
				Else If irField And declarator And declarator.arrayDimensions.length Then
					irField.initializer = LowerFieldArrayAllocation(member, declarator)
				End If
			Next
			currentReceiver = Null
			currentStruct = Null
		Next
	End Method

	Method BoundVariableForSymbol:TBoundVariable(symbol:TSymbol)
		If Not symbol Or Not symbol.containingScope Or Not symbol.containingScope.owner Then Return Null
		Local ownerDeclaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(symbol.containingScope.owner.declaration)
		If Not ownerDeclaration Or Not ownerDeclaration.body Then Return Null
		Local body:TBoundBlockStatement = TBoundBlockStatement(analysis.model.BoundStatement(ownerDeclaration.body))
		Return FindBoundVariable(body, symbol)
	End Method

	Method FindBoundVariable:TBoundVariable(body:TBoundBlockStatement, symbol:TSymbol)
		If Not body Or Not symbol Then Return Null
		For Local statement:TBoundStatement = EachIn body.statements
			Local variables:TBoundVariableDeclarationStatement = TBoundVariableDeclarationStatement(statement)
			If variables Then
				For Local variable:TBoundVariable = EachIn variables.variables
					If variable And variable.symbol = symbol Then Return variable
				Next
			End If
		Next
		Return Null
	End Method

	Method LowerFieldArrayAllocation:TCompilerIrExpression(symbol:TSymbol, declarator:TVariableDeclaratorSyntax)
		Local variable:TBoundVariable = New TBoundVariable
		variable.symbol = symbol
		variable.arrayDimensions = New TBoundExpression[declarator.arrayDimensions.length]
		For Local index:Int = 0 Until declarator.arrayDimensions.length
			variable.arrayDimensions[index] = analysis.model.BoundExpression(declarator.arrayDimensions[index])
		Next
		Return LowerDeclaredArrayAllocation(variable, declarator)
	End Method

	Method CaptureConstructorChain:Int(routine:TCompilerIrFunction, boundBody:TBoundBlockStatement)
		If Not routine Or Not boundBody Or Not boundBody.statements.length Then Return 0
		Local expressionStatement:TBoundExpressionStatement = TBoundExpressionStatement(boundBody.statements[0])
		If Not expressionStatement Then Return 0
		Local call:TBoundCallExpression = TBoundCallExpression(expressionStatement.expression)
		Local chainReceiver:TBoundSelfExpression
		If call Then chainReceiver = TBoundSelfExpression(call.receiver)
		If Not call Or Not chainReceiver Or Not call.resolvedCall Or Not call.resolvedCall.routine Then Return 0
		Local target:TCompilerIrFunction = TCompilerIrFunction(functionsBySymbol.ValueForKey(call.resolvedCall.routine))
		Local importedTarget:TCompilerIrImportedConstructor
		If Not target And chainReceiver.isSuper Then
			Local importedBase:TCompilerIrImportedClass = ImportedClassForType(chainReceiver.semanticType)
			If importedBase And importedBase.isGenericSpecialization Then
				importedTarget = ImportedConstructorForClass(importedBase, call.resolvedCall.routine, call.resolvedCall.parameterTypes, call.syntax)
			End If
		End If
		If Not target And Not importedTarget Then importedTarget = ImportedConstructor(call.resolvedCall.routine, call.syntax)
		If (Not target Or target.lifecycleKind <> IR_LIFECYCLE_CONSTRUCTOR) And Not importedTarget Then Return 0
		If routine.ownerStructId.length Then
			If importedTarget Then
				AddUnsupported("BMXC1200", TBccMessages.IrLoweringStructConstructorCannotDelegateToImportedType(), call.syntax)
				Return 0
			End If
			If target.ownerStructId <> routine.ownerStructId Then
				AddUnsupported("BMXC1200", TBccMessages.IrLoweringStructConstructorDelegationRequiresSameStruct(), call.syntax)
				Return 0
			End If
			routine.constructorChainKind = IR_CONSTRUCTOR_CHAIN_SAME_TYPE
		Else If target And target.ownerClassId = routine.ownerClassId Then
			routine.constructorChainKind = IR_CONSTRUCTOR_CHAIN_SAME_TYPE
		Else
			routine.constructorChainKind = IR_CONSTRUCTOR_CHAIN_BASE
		End If
		If target Then routine.chainedConstructorFunctionId = target.functionId
		If importedTarget Then routine.chainedImportedConstructorId = importedTarget.constructorId
		Local argumentsSucceeded:Int
		routine.chainedConstructorArguments = LowerResolvedArguments(call.arguments, call.resolvedCall.routine, call.syntax, argumentsSucceeded, call.resolvedCall)
		If Not argumentsSucceeded Then Return 0
		If importedTarget Then
			Local importedOwner:TCompilerIrImportedClass = ImportedClassById(importedTarget.declaringImportedClassId)
			If importedOwner And importedOwner.isGenericSpecialization Then NormalizeGenericManagedConstructorDefaults(routine.chainedConstructorArguments, importedTarget.parameters)
		End If
		Return 1
	End Method

	Method ValidateStructConstructorChains()
		Local completed:TMap = New TMap
		Local visiting:TMap = New TMap
		For Local routine:TCompilerIrFunction = EachIn result.functions
			If routine.ownerStructId.length And routine.lifecycleKind = IR_LIFECYCLE_CONSTRUCTOR Then ValidateStructConstructorChain(routine, completed, visiting)
		Next
	End Method

	Method ValidateStructConstructorChain(routine:TCompilerIrFunction, completed:TMap, visiting:TMap)
		If Not routine Or completed.Contains(routine.functionId) Then Return
		If visiting.Contains(routine.functionId) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC1201", TBccMessages.IrLoweringRecursiveStructConstructorDelegation(routine.name), routine.source.path, routine.source.span)]
			Return
		End If
		visiting.Insert(routine.functionId, routine.functionId)
		If routine.chainedConstructorFunctionId.length Then ValidateStructConstructorChain(FunctionById(routine.chainedConstructorFunctionId), completed, visiting)
		visiting.Remove(routine.functionId)
		completed.Insert(routine.functionId, routine.functionId)
	End Method

	Method ValidateTopLevelDeclarations()
		For Local document:TSourceDocumentModel = EachIn documents
			If Not document Or Not document.tree Or Not document.tree.root Then Continue
			ValidateTopLevelNodes(document.tree.root.members)
		Next
	End Method

	Method ValidateTopLevelNodes(nodes:TSyntaxNode[])
		For Local node:TSyntaxNode = EachIn nodes
			If TTypeDeclarationSyntax(node) Then
			Else If TEnumDeclarationSyntax(node) Then
				Local enumSymbol:TSymbol = analysis.model.DeclaredSymbol(node)
				If Not enumSymbol Or Not enumsBySymbol.Contains(enumSymbol) Then AddUnsupported("BMXC1101", TBccMessages.IrLoweringEnumDeclarationCouldNotBeLowered(), node)
			Else If TExternBlockSyntax(node) Then
				ValidateExternBlock(TExternBlockSyntax(node))
			End If
		Next
	End Method

	Method ValidateExternBlock(external:TExternBlockSyntax)
		If Not external Or Not external.body Then Return
		ValidateExternStatements(external.body.statements)
	End Method

	Method ValidateExternStatements(nodes:TSyntaxNode[])
		For Local node:TSyntaxNode = EachIn nodes
			Local routineDeclaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(node)
			If routineDeclaration Then
				Local routineSymbol:TSymbol = SymbolForDeclaration(routineDeclaration)
				If Not ExternalFunction(routineSymbol, routineDeclaration) Then
					If Not routineSymbol Or Not routineSymbol.isExternal Or routineSymbol.kind <> SYMBOL_ROUTINE Then AddUnsupported("BMXC1102", TBccMessages.IrLoweringExternRoutineRequiresNativeAbiBinding(), routineDeclaration)
				End If
				Continue
			End If
			Local variables:TVariableDeclarationStatementSyntax = TVariableDeclarationStatementSyntax(node)
			If variables Then
				For Local declarator:TVariableDeclaratorSyntax = EachIn variables.declarators
					Local symbol:TSymbol = SymbolForDeclaration(declarator)
					' Extern Const declarations are compile-time BlitzMax
					' values. They publish no native storage and therefore need
					' no external-Global IR record.
					If symbol And symbol.kind = SYMBOL_CONST Then Continue
					If Not ResolveExternalGlobal(symbol, declarator) Then
						If Not symbol Or Not symbol.isExternal Or symbol.kind <> SYMBOL_GLOBAL Then AddUnsupported("BMXC1102", TBccMessages.IrLoweringExternVariableRequiresGlobalNativeAbiBinding(), declarator)
					End If
				Next
				Continue
			End If
			Local typeDeclaration:TTypeDeclarationSyntax = TTypeDeclarationSyntax(node)
			If typeDeclaration Then
				Local symbol:TSymbol = SymbolForDeclaration(typeDeclaration)
				If symbol And symbol.kind = SYMBOL_INTERFACE And symbol.isExternal Then Continue
				Local irStruct:TCompilerIrStruct
				If symbol And symbol.kind = SYMBOL_STRUCT Then irStruct = TCompilerIrStruct(structsBySymbol.ValueForKey(symbol))
				If irStruct Then Continue
				AddUnsupported("BMXC1102", TBccMessages.IrLoweringExternTypeRequiresStructAbiDeclaration(), typeDeclaration)
				Continue
			End If
			AddUnsupported("BMXC1102", TBccMessages.IrLoweringExternBlockDeclarationUnsupported(), node)
		Next
	End Method

	Method LowerBlock:TCompilerIrBlock(bound:TBoundBlockStatement, firstStatement:Int = 0)
		Local block:TCompilerIrBlock = New TCompilerIrBlock
		If bound Then block.source = SourceOf(bound.syntax)
		If Not bound Then
			Local message:TLocalisedMessage = TBccMessages.IrLoweringBoundStatementBodyNotAvailable()
			Local syntax:TSyntaxNode
			If currentRoutineSymbol Then
				message = TBccMessages.IrLoweringBoundStatementBodyNotAvailableRoutine(currentRoutineSymbol.QualifiedName())
				syntax = currentRoutineSymbol.declaration
			End If
			AddUnsupported("BMXC1000", message, syntax)
			Return block
		End If
		For Local index:Int = firstStatement Until bound.statements.length
			Local variables:TBoundVariableDeclarationStatement = TBoundVariableDeclarationStatement(bound.statements[index])
			If variables And variables.variables.length > 1 Then
				' Binding already assigned a distinct semantic symbol and
				' initializer to every declarator. Expand the statement into
				' ordered IR declarations without reconstructing or reparsing it.
				Local coverageMarked:Int
				For Local variable:TBoundVariable = EachIn variables.variables
					Local single:TBoundVariableDeclarationStatement = New TBoundVariableDeclarationStatement
					single.boundKind = BOUND_STATEMENT_VARIABLE_DECLARATION
					single.syntax = variables.syntax
					single.variables = [variable]
					Local loweredVariable:TCompilerIrStatement = LowerStatement(single)
					If loweredVariable Then
						If Not coverageMarked Then
							MarkCoveragePoint(loweredVariable, variables.syntax)
							coverageMarked = loweredVariable.coveragePoint
						End If
						block.statements :+ [loweredVariable]
					End If
				Next
				Continue
			End If
			Local lowered:TCompilerIrStatement = LowerStatement(bound.statements[index])
			If lowered Then
				MarkCoveragePoint(lowered, bound.statements[index].syntax)
				block.statements :+ [lowered]
			End If
		Next
		Return block
	End Method

	Method LowerStatement:TCompilerIrStatement(bound:TBoundStatement)
		If Not bound Then Return Null
		If bound.boundKind = BOUND_STATEMENT_ERROR And IsCompilationDirective(bound.syntax) Then Return Null
		Local variables:TBoundVariableDeclarationStatement = TBoundVariableDeclarationStatement(bound)
		If variables Then
			Local declarationSyntax:TVariableDeclarationStatementSyntax = TVariableDeclarationStatementSyntax(bound.syntax)
			Local isThreadedGlobal:Int = declarationSyntax And declarationSyntax.declarationToken And declarationSyntax.declarationToken.text.ToLower() = "threadedglobal"
			If variables.variables.length <> 1 Then
				AddUnsupported("BMXC1001", TBccMessages.IrLoweringMultipleDeclaratorsUnsupported(), bound.syntax)
				Return Null
			End If
			Local variable:TBoundVariable = variables.variables[0]
			If Not variable Or Not variable.symbol Then
				AddUnsupported("BMXC1002", TBccMessages.IrLoweringVariableDeclarationSemanticSymbolMissing(), bound.syntax)
				Return Null
			End If
			' Open generic static storage, including ThreadedGlobal, is owned by
			' the canonical specialization unit and represented in the ordinary
			' application IR as an external specialization global.
			If GenericStaticMemberSymbol(variable.symbol) Then Return Null
			Local staticArrayType:TStaticArraySemanticType = TStaticArraySemanticType(variable.symbol.declaredType)
			Local callableType:TCallableSemanticType = TCallableSemanticType(variable.symbol.declaredType)
			If callableType And ((variable.symbol.kind <> SYMBOL_LOCAL And variable.symbol.kind <> SYMBOL_GLOBAL) Or Not IsSupportedCallableType(callableType)) Then
				AddUnsupported("BMXC1185", TBccMessages.IrLoweringCallableStorageRequiresCompatibleDeclaration(), bound.syntax)
				Return Null
			End If
			If Not IsSupportedValueType(variable.symbol.declaredType) And Not IsSupportedStaticArrayType(staticArrayType) And Not callableType Then
				AddUnsupported("BMXC1003", TBccMessages.IrLoweringVariableTypeOutsideScalarSlice(TypeName(variable.symbol.declaredType)), bound.syntax)
				Return Null
			End If
			If staticArrayType And variable.initializer Then
				AddUnsupported("BMXC1019", TBccMessages.IrLoweringStaticArrayDeclarationRequiresDefaultInitialization(), bound.syntax)
				Return Null
			End If
			If staticArrayType Then
				Local importedStaticArrayStruct:TCompilerIrImportedStruct = ImportedStructForType(staticArrayType.elementType)
				If importedStaticArrayStruct And Not ImportedStructHasDefaultHelper(importedStaticArrayStruct) Then
					AddUnsupported("BMXC1021", TBccMessages.IrLoweringImportedStructStaticArrayDeclarationElementHelperMissing(TypeName(staticArrayType.elementType)), bound.syntax)
					Return Null
				End If
			End If
			Local resultVariable:TCompilerIrVariableDeclaration = New TCompilerIrVariableDeclaration
			resultVariable.kind = IR_STATEMENT_VARIABLE
			resultVariable.source = SourceOf(bound.syntax)
			Local symbolPrefix:String = "v"
			If variable.symbol.kind = SYMBOL_GLOBAL Or variable.symbol.kind = SYMBOL_CONST Then symbolPrefix = "g"
			resultVariable.symbolId = RegisterSymbol(variable.symbol, symbolPrefix)
			If variable.symbol.containingScope And variable.symbol.containingScope.owner Then
				Local variableOwner:TCompilerIrClass = TCompilerIrClass(classesBySymbol.ValueForKey(variable.symbol.containingScope.owner))
				If variableOwner Then resultVariable.ownerClassId = variableOwner.classId
				Local variableStructOwner:TCompilerIrStruct = TCompilerIrStruct(structsBySymbol.ValueForKey(variable.symbol.containingScope.owner))
				If variableStructOwner Then resultVariable.ownerStructId = variableStructOwner.structId
			End If
			resultVariable.name = variable.symbol.name
			resultVariable.semanticType = TypeName(variable.symbol.declaredType)
			If callableType Then
				resultVariable.callableReturnType = TypeName(callableType.returnType)
				resultVariable.callableParameters = CallableParameters(callableType)
				resultVariable.callableCallingConvention = callableType.callingConvention
				Local callableDeclarator:TVariableDeclaratorSyntax = TVariableDeclaratorSyntax(variable.symbol.declaration)
				If callableDeclarator And callableDeclarator.callableType Then ApplyCallableParameterNames(resultVariable.callableParameters, callableDeclarator.callableType)
			End If
			Local variableArrayType:TArraySemanticType = TArraySemanticType(variable.symbol.declaredType)
			Local variableArrayCallable:TCallableSemanticType
			If variableArrayType Then variableArrayCallable = TCallableSemanticType(variableArrayType.elementType)
			If variableArrayCallable Then
				resultVariable.arrayCallableReturnType = TypeName(variableArrayCallable.returnType)
				resultVariable.arrayCallableParameters = CallableParameters(variableArrayCallable)
				resultVariable.arrayCallableCallingConvention = variableArrayCallable.callingConvention
				resultVariable.arrayCallableRank = variableArrayType.rank
				Local callableDeclarator:TVariableDeclaratorSyntax = TVariableDeclaratorSyntax(variable.symbol.declaration)
				If callableDeclarator And callableDeclarator.callableType Then ApplyCallableParameterNames(resultVariable.arrayCallableParameters, callableDeclarator.callableType)
			End If
			resultVariable.storage = StorageName(variable.symbol)
			' A declared dynamic-array extent is an executable initializer even
			' though the bound model represents it separately from an `=` value.
			' Debug builds predeclare locals for stable debugger addresses, so this
			' must be assigned at its source position rather than evaluated at entry.
			resultVariable.hasExplicitInitializer = variable.initializer <> Null Or variable.arrayDimensions.length > 0
			resultVariable.visibility = variable.symbol.visibility
			resultVariable.isPublished = variable.symbol.kind = SYMBOL_GLOBAL And currentRoutine And currentRoutine.isGlobalEntry And analysis.model.moduleName.length > 0 And variable.symbol.visibility = VISIBILITY_PUBLIC
			If variable.symbol.kind = SYMBOL_GLOBAL And currentRoutine And currentRoutine.isGlobalEntry Then resultVariable.abiName = TCompilerAbiNamer.GlobalName(analysis.model, variable.symbol, resultVariable.symbolId)
			If variable.symbol.kind = SYMBOL_GLOBAL And genericPlan And genericPlan.specializationGlobalAbis.Contains(variable.symbol) Then
				resultVariable.abiName = String(genericPlan.specializationGlobalAbis.ValueForKey(variable.symbol))
				resultVariable.isSpecializationLinked = True
			End If
			resultVariable.isReadOnly = variable.symbol.isReadOnly Or variable.symbol.kind = SYMBOL_CONST
			resultVariable.isThreadedGlobal = isThreadedGlobal
			resultVariable.metadata = MetadataOf(variable.symbol)
			If staticArrayType Then
				resultVariable.isStaticArray = True
				resultVariable.staticArrayElementType = TypeName(staticArrayType.elementType)
				Local staticArrayStruct:TCompilerIrStruct = StructForType(staticArrayType.elementType)
				Local staticArrayImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(staticArrayType.elementType)
				If staticArrayStruct Then resultVariable.staticArrayStructId = staticArrayStruct.structId
				If staticArrayImportedStruct Then resultVariable.staticArrayImportedStructId = staticArrayImportedStruct.importedStructId
				resultVariable.staticArrayLength = staticArrayType.length
			Else If variable.symbol.kind = SYMBOL_CONST Then
				Local constantValue:TConstantValue = analysis.model.SymbolConstantValue(variable.symbol)
				If constantValue Then
					resultVariable.initializer = LowerConstantDefault(constantValue, variable.symbol.declaredType, variable.symbol, bound.syntax)
					If resultVariable.ownerClassId.length Or (options And options.debugInstrumentation) Then
						resultVariable.debugConstantStringLiteralId = RegisterStringValue(DebugConstantText(constantValue), resultVariable.source).literalId
					End If
				End If
			Else If variable.initializer Then
				resultVariable.initializer = LowerExpression(variable.initializer)
			Else If variable.arrayDimensions.length Then
				resultVariable.initializer = LowerDeclaredArrayAllocation(variable, bound.syntax)
			Else If callableType Then
				resultVariable.initializer = CallableDefault(callableType, resultVariable.source)
			Else If TClosureSemanticType(variable.symbol.declaredType) Then
				resultVariable.initializer = ManagedDefault(TypeName(variable.symbol.declaredType), IR_MANAGED_REFERENCE_CLOSURE, resultVariable.source)
			Else If StructForType(variable.symbol.declaredType) Or ImportedStructForType(variable.symbol.declaredType) Then
				resultVariable.initializer = StructDefault(variable.symbol.declaredType, resultVariable.source, bound.syntax)
			Else If IsStringType(variable.symbol.declaredType) Then
				resultVariable.initializer = ManagedDefault("String", IR_MANAGED_REFERENCE_STRING, resultVariable.source)
			Else If IsArrayType(variable.symbol.declaredType) Then
				resultVariable.initializer = ManagedDefault(TypeName(variable.symbol.declaredType), IR_MANAGED_REFERENCE_ARRAY, resultVariable.source)
			Else If IsObjectReferenceType(variable.symbol.declaredType) Then
				resultVariable.initializer = ManagedDefault(TypeName(variable.symbol.declaredType), IR_MANAGED_REFERENCE_OBJECT, resultVariable.source)
			Else If EnumForType(variable.symbol.declaredType) Then
				resultVariable.initializer = EnumDefault(variable.symbol.declaredType, resultVariable.source)
			Else
				resultVariable.initializer = ScalarDefault(TypeName(variable.symbol.declaredType), resultVariable.source)
			End If
			Local variableCapturePlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansBySymbol.ValueForKey(variable.symbol))
			If variable.symbol.kind = SYMBOL_LOCAL And variableCapturePlan Then
				Local capturedInitialization:TCompilerIrAssignment = New TCompilerIrAssignment
				capturedInitialization.kind = IR_STATEMENT_ASSIGNMENT
				capturedInitialization.source = resultVariable.source
				capturedInitialization.target = CaptureFieldAccess(variableCapturePlan, variable.symbol, variable.symbol.declaredType, resultVariable.source)
				capturedInitialization.value = resultVariable.initializer
				Return capturedInitialization
			End If
			Return resultVariable
		End If

		Local assignment:TBoundAssignmentStatement = TBoundAssignmentStatement(bound)
		If assignment Then
			Local assignmentTarget:TBoundExpression = assignment.target
			Local ascribedTarget:TBoundConversionExpression = TBoundConversionExpression(assignmentTarget)
			If ascribedTarget And ascribedTarget.conversionKind = CONVERSION_IDENTITY Then assignmentTarget = ascribedTarget.operand
			Local arrayTarget:TBoundIndexExpression = TBoundIndexExpression(assignmentTarget)
			If assignment.operatorText = "=" And assignment.indexSetterAccess And assignment.indexSetterAccess.accessKind = INDEX_ACCESS_OPERATOR And assignment.indexSetterAccess.resolvedCall And arrayTarget Then
				Local setterCall:TBoundCallExpression = New TBoundCallExpression
				setterCall.boundKind = BOUND_EXPRESSION_CALL
				setterCall.syntax = arrayTarget.syntax
				setterCall.semanticType = assignment.indexSetterAccess.resultType
				setterCall.isSynthetic = True
				setterCall.resolvedCall = assignment.indexSetterAccess.resolvedCall
				setterCall.receiver = arrayTarget.receiver
				setterCall.arguments = arrayTarget.indexes + [assignment.value]
				Local setterStatement:TCompilerIrExpressionStatement = New TCompilerIrExpressionStatement
				setterStatement.kind = IR_STATEMENT_EXPRESSION
				setterStatement.source = SourceOf(bound.syntax)
				setterStatement.expression = LowerExpression(setterCall)
				Return setterStatement
			End If
			If assignment.operatorText <> "=" And assignment.indexAccess And assignment.indexAccess.accessKind = INDEX_ACCESS_OPERATOR And assignment.indexAccess.resolvedCall And assignment.indexSetterAccess And assignment.indexSetterAccess.accessKind = INDEX_ACCESS_OPERATOR And assignment.indexSetterAccess.resolvedCall And arrayTarget Then
				Return LowerCompoundIndexAssignment(assignment, arrayTarget, bound)
			End If
			If assignment.resolvedCall And assignment.resolvedCall.routine Then
				If assignment.resolvedCall.routine.name = ":=" Then
					Local initialization:TCompilerIrStatement = LowerObjectAssignmentInitialization(assignment, assignmentTarget)
					If initialization Then Return initialization
				End If
				Local operatorStatement:TCompilerIrExpressionStatement = New TCompilerIrExpressionStatement
				operatorStatement.kind = IR_STATEMENT_EXPRESSION
				operatorStatement.source = SourceOf(bound.syntax)
				operatorStatement.expression = LowerResolvedOperatorCall(assignment.resolvedCall, assignmentTarget, [assignment.value], assignment.target)
				Return operatorStatement
			End If
			Local supportedArrayTarget:Int = arrayTarget And arrayTarget.access And (arrayTarget.access.accessKind = INDEX_ACCESS_ARRAY Or arrayTarget.access.accessKind = INDEX_ACCESS_STATIC_ARRAY Or arrayTarget.access.accessKind = INDEX_ACCESS_POINTER)
			Local memberTarget:TBoundMemberExpression = TBoundMemberExpression(assignmentTarget)
			Local supportedFieldTarget:Int = memberTarget And memberTarget.access And memberTarget.access.member And (fieldsBySymbol.Contains(memberTarget.access.member) Or structFieldsBySymbol.Contains(memberTarget.access.member) Or IsImportedFieldSymbol(memberTarget.access.member) Or IsImportedStructFieldSymbol(memberTarget.access.member))
			Local supportedStaticGlobalTarget:Int = memberTarget And memberTarget.access And memberTarget.access.member And memberTarget.access.member.kind = SYMBOL_GLOBAL
			If Not supportedFieldTarget And memberTarget And memberTarget.receiver And memberTarget.access And memberTarget.access.member Then
				Local genericFieldOwner:TCompilerIrImportedClass = ImportedClassForType(memberTarget.receiver.semanticType)
				If Not genericFieldOwner Or Not genericFieldOwner.isGenericSpecialization Then genericFieldOwner = GenericImportedBaseForType(memberTarget.receiver.semanticType, memberTarget.access.member.containingScope.owner)
				supportedFieldTarget = GenericImportedField(genericFieldOwner, memberTarget.access.member, memberTarget.receiver.semanticType) <> Null
				If Not supportedFieldTarget Then
					Local genericStructFieldOwner:TCompilerIrImportedStruct = ImportedStructForType(memberTarget.receiver.semanticType)
					supportedFieldTarget = GenericImportedStructField(genericStructFieldOwner, memberTarget.access.member) <> Null
				End If
			End If
			If Not TBoundSymbolExpression(assignmentTarget) And Not supportedArrayTarget And Not supportedFieldTarget And Not supportedStaticGlobalTarget Then
				AddUnsupported("BMXC1005", TBccMessages.IrLoweringAssignmentTargetUnsupported(), bound.syntax)
				Return Null
			End If
			Local stableManagedConcatTarget:Int = TBoundSymbolExpression(assignmentTarget) <> Null Or supportedStaticGlobalTarget
			If supportedFieldTarget And memberTarget Then stableManagedConcatTarget = Not memberTarget.receiver Or IsStableBoundReceiver(memberTarget.receiver)
			If supportedArrayTarget And arrayTarget And arrayTarget.access.accessKind = INDEX_ACCESS_ARRAY Then stableManagedConcatTarget = IsStableBoundIndexTarget(arrayTarget)
			Local stringConcatAssignment:Int = assignment.operatorText = ":+" And IsStringType(assignment.target.semanticType) And stableManagedConcatTarget
			Local arrayConcatAssignment:Int = assignment.operatorText = ":+" And IsArrayType(assignment.target.semanticType) And stableManagedConcatTarget
			Local pointerArithmeticAssignment:Int = IsPointerType(assignment.target.semanticType) And (assignment.operatorText = ":+" Or assignment.operatorText = ":-")
			Local enumCompoundAssignment:Int = EnumForType(assignment.target.semanticType) <> Null And SupportedCompoundAssignmentOperator(assignment.operatorText)
			If assignment.operatorText <> "=" And Not stringConcatAssignment And Not arrayConcatAssignment And Not pointerArithmeticAssignment And Not enumCompoundAssignment And (Not IsNumericType(assignment.target.semanticType) Or Not SupportedCompoundAssignmentOperator(assignment.operatorText)) Then
				AddUnsupported("BMXC1005", TBccMessages.IrLoweringCompoundAssignmentTargetUnsupported(), bound.syntax)
				Return Null
			End If
			Local resultAssignment:TCompilerIrAssignment = New TCompilerIrAssignment
			resultAssignment.kind = IR_STATEMENT_ASSIGNMENT
			resultAssignment.operatorText = assignment.operatorText
			resultAssignment.source = SourceOf(bound.syntax)
			Local previousPreserveStructLValue:Int = preserveStructLValue
			preserveStructLValue = True
			resultAssignment.target = LowerExpression(assignmentTarget)
			preserveStructLValue = previousPreserveStructLValue
			If assignment.operatorText = "=" Then
				resultAssignment.value = LowerContextualExpression(assignment.value, assignment.target.semanticType)
			Else If stringConcatAssignment Then
				' A String :+ assignment has the same operand coercion as ordinary
				' String +. Keep the conversion explicit in typed IR before the C
				' backend maps the concatenation to bbStringConcat.
				resultAssignment.value = LowerStringOperand(assignment.value)
			Else
				resultAssignment.value = LowerExpression(assignment.value)
			End If
			If stringConcatAssignment And resultAssignment.target And resultAssignment.value Then
				Local concat:TCompilerIrStringConcat = New TCompilerIrStringConcat
				concat.kind = IR_EXPRESSION_STRING_CONCAT
				concat.semanticType = TypeName(assignment.target.semanticType)
				concat.source = SourceOf(bound.syntax)
				concat.left = resultAssignment.target
				concat.right = resultAssignment.value
				resultAssignment.operatorText = "="
				resultAssignment.value = SequenceStringConcat(concat, bound.syntax)
			End If
			If arrayConcatAssignment And resultAssignment.target And resultAssignment.value Then
				Local arrayType:TArraySemanticType = TArraySemanticType(assignment.target.semanticType)
				Local arrayConcat:TCompilerIrArrayConcat = New TCompilerIrArrayConcat
				arrayConcat.kind = IR_EXPRESSION_ARRAY_CONCAT
				arrayConcat.semanticType = TypeName(assignment.target.semanticType)
				arrayConcat.source = SourceOf(bound.syntax)
				arrayConcat.elementType = TypeName(arrayType.elementType)
				arrayConcat.elementEncoding = ArrayElementEncoding(arrayType.elementType)
				Local concatEnum:TCompilerIrEnum = EnumForType(arrayType.elementType)
				If concatEnum Then arrayConcat.enumId = concatEnum.enumId
				Local concatStruct:TCompilerIrStruct = StructForType(arrayType.elementType)
				Local concatImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(arrayType.elementType)
				If concatStruct Then arrayConcat.structId = concatStruct.structId
				If concatImportedStruct Then arrayConcat.importedStructId = concatImportedStruct.importedStructId
				arrayConcat.left = resultAssignment.target
				arrayConcat.right = resultAssignment.value
				resultAssignment.operatorText = "="
				resultAssignment.value = SequenceArrayConcat(arrayConcat, bound.syntax)
			End If
			Return resultAssignment
		End If

		Local expressionStatement:TBoundExpressionStatement = TBoundExpressionStatement(bound)
		If expressionStatement Then
			Local resultExpression:TCompilerIrExpressionStatement = New TCompilerIrExpressionStatement
			resultExpression.kind = IR_STATEMENT_EXPRESSION
			resultExpression.source = SourceOf(bound.syntax)
			resultExpression.expression = LowerExpression(expressionStatement.expression)
			Return resultExpression
		End If

		Local returned:TBoundReturnStatement = TBoundReturnStatement(bound)
		If returned Then
			Local resultReturn:TCompilerIrReturn = New TCompilerIrReturn
			resultReturn.kind = IR_STATEMENT_RETURN
			resultReturn.source = SourceOf(bound.syntax)
			If returned.expression Then resultReturn.expression = LowerExpression(returned.expression)
			resultReturn.cleanupSteps = CopyActiveReturnCleanupSteps()
			Return resultReturn
		End If

		Local yielded:TBoundYieldStatement = TBoundYieldStatement(bound)
		If yielded Then
			Local resultYield:TCompilerIrYield = New TCompilerIrYield
			resultYield.kind = IR_STATEMENT_YIELD
			resultYield.source = SourceOf(bound.syntax)
			resultYield.expression = LowerExpression(yielded.expression)
			resultYield.exceptionFrameDepth = activeYieldExceptionFrameDepth
			resultYield.cleanupSteps = CopyActiveReturnCleanupSteps()
			Return resultYield
		End If

		Local thrown:TBoundThrowStatement = TBoundThrowStatement(bound)
		If thrown Then
			If Not thrown.expression Or Not IsManagedReferenceType(thrown.expression.semanticType) Then
				AddUnsupported("BMXC1215", TBccMessages.IrLoweringThrowRequiresManagedExpression(), bound.syntax)
				Return Null
			End If
			Local resultThrow:TCompilerIrThrow = New TCompilerIrThrow
			resultThrow.kind = IR_STATEMENT_THROW
			resultThrow.source = SourceOf(bound.syntax)
			resultThrow.expression = LowerExpression(thrown.expression)
			Return resultThrow
		End If

		Local asserted:TBoundAssertStatement = TBoundAssertStatement(bound)
		If asserted Then
			If Not IsAssertConditionType(asserted.condition.semanticType) Then
				AddUnsupported("BMXC1204", TBccMessages.IrLoweringAssertConditionTypeNotConvertibleToTruth(TypeName(asserted.condition.semanticType)), bound.syntax)
				Return Null
			End If
			If asserted.message And Not IsAssertMessageType(asserted.message.semanticType) Then
				AddUnsupported("BMXC1205", TBccMessages.IrLoweringAssertMessageTypeNotConvertibleToString(TypeName(asserted.message.semanticType)), bound.syntax)
				Return Null
			End If
			' Assertions are a debug-build language feature, independent of the
			' desktop debugger callbacks unavailable on embedded targets. Release
			' builds evaluate neither the condition nor the lazy failure message.
			If Not options Or options.buildMode.ToLower() <> "debug" Then Return Null
			Local resultAssert:TCompilerIrAssert = New TCompilerIrAssert
			resultAssert.kind = IR_STATEMENT_ASSERT
			resultAssert.source = SourceOf(bound.syntax)
			resultAssert.condition = LowerCondition(asserted.condition)
			If asserted.message Then
				resultAssert.message = LowerAssertMessage(asserted.message, bound.syntax)
			Else
				resultAssert.message = StringValueExpression("Assert failed", resultAssert.source)
			End If
			Return resultAssert
		End If

		Local released:TBoundReleaseStatement = TBoundReleaseStatement(bound)
		If released Then
			If Not released.expression Or Not TConversionClassifier.IsIntegral(released.expression.semanticType) Then
				AddUnsupported("BMXC1216", TBccMessages.IrLoweringReleaseRequiresIntegerHandle(), bound.syntax)
				Return Null
			End If
			Local resultRelease:TCompilerIrRelease = New TCompilerIrRelease
			resultRelease.kind = IR_STATEMENT_RELEASE
			resultRelease.source = SourceOf(bound.syntax)
			resultRelease.expression = LowerExpression(released.expression)
			Return resultRelease
		End If

		Local selected:TBoundSelectStatement = TBoundSelectStatement(bound)
		If selected Then
			Local selectorEnum:TCompilerIrEnum = EnumForType(selected.expression.semanticType)
			Local selectorIsString:Int = IsStringType(selected.expression.semanticType)
			Local selectorUsesManagedIdentity:Int = IsObjectReferenceType(selected.expression.semanticType) Or TArraySemanticType(selected.expression.semanticType) <> Null
			If Not selectorIsString And Not selectorEnum And Not IsNumericType(selected.expression.semanticType) And Not IsPointerType(selected.expression.semanticType) And Not selectorUsesManagedIdentity Then
				AddUnsupported("BMXC1212", TBccMessages.IrLoweringSelectSelectorTypeUnsupported(TypeName(selected.expression.semanticType)), bound.syntax)
				Return Null
			End If
			Local resultSelect:TCompilerIrSelect = New TCompilerIrSelect
			resultSelect.kind = IR_STATEMENT_SELECT
			resultSelect.source = SourceOf(bound.syntax)
			resultSelect.selector = LowerExpression(selected.expression)
			If Not resultSelect.selector Then Return Null
			resultSelect.selectorTemporaryId = NewTemporaryId()
			resultSelect.selectorType = TypeName(selected.expression.semanticType)
			resultSelect.stringComparison = selectorIsString
			resultSelect.managedIdentityComparison = selectorUsesManagedIdentity
			resultSelect.cases = New TCompilerIrSelectCase[selected.cases.length]
			For Local caseIndex:Int = 0 Until selected.cases.length
				Local selectedCase:TBoundSelectCase = selected.cases[caseIndex]
				Local resultCase:TCompilerIrSelectCase = New TCompilerIrSelectCase
				resultCase.source = SourceOf(selectedCase.syntax)
				resultCase.values = New TCompilerIrExpression[selectedCase.values.length]
				For Local valueIndex:Int = 0 Until selectedCase.values.length
					resultCase.values[valueIndex] = LowerExpression(selectedCase.values[valueIndex])
					If Not resultCase.values[valueIndex] Then Return Null
				Next
				resultCase.body = LowerBlock(selectedCase.body)
				resultSelect.cases[caseIndex] = resultCase
			Next
			If selected.defaultBody Then resultSelect.defaultBody = LowerBlock(selected.defaultBody)
			Return resultSelect
		End If

		Local guarded:TBoundTryStatement = TBoundTryStatement(bound)
		If guarded Then
			If Not guarded.catches.length And Not guarded.finallyBody Then
				AddUnsupported("BMXC1213", TBccMessages.IrLoweringTryRequiresCatchOrFinally(), bound.syntax)
				Return Null
			End If
			Local resultTry:TCompilerIrTry = New TCompilerIrTry
			resultTry.kind = IR_STATEMENT_TRY
			resultTry.source = SourceOf(bound.syntax)
			resultTry.tryId = "try" + nextUsingId
			nextUsingId :+ 1
			If guarded.finallyBody Then resultTry.finallyBody = LowerBlock(guarded.finallyBody)
			Local tryCleanupStep:TCompilerIrCleanupStep = New TCompilerIrCleanupStep
			tryCleanupStep.finallyBody = resultTry.finallyBody
			activeTryFinallyBlocks :+ [resultTry.finallyBody]
			activeReturnCleanupSteps :+ [tryCleanupStep]
			If guarded.finallyBody And guarded.catches.length Then
				' Combined routing is an outer Try/Finally containing an inner
				' Try/Catch. A transfer from the protected body leaves both
				' exception frames; a transfer from Catch leaves only Finally.
				Local catchFrameCleanup:TCompilerIrCleanupStep = New TCompilerIrCleanupStep
				activeReturnCleanupSteps :+ [catchFrameCleanup]
			End If
			activeTryBodyDepth :+ 1
			activeYieldExceptionFrameDepth :+ (guarded.catches.length > 0) + (guarded.finallyBody <> Null)
			resultTry.body = LowerBlock(guarded.body)
			activeYieldExceptionFrameDepth :- (guarded.catches.length > 0) + (guarded.finallyBody <> Null)
			activeTryBodyDepth :- 1
			If guarded.finallyBody And guarded.catches.length Then activeReturnCleanupSteps = activeReturnCleanupSteps[..activeReturnCleanupSteps.length - 1]
			If guarded.catches.length And Not guarded.finallyBody Then activeReturnCleanupSteps = activeReturnCleanupSteps[..activeReturnCleanupSteps.length - 1]
			activeTryFinallyBlocks = activeTryFinallyBlocks[..activeTryFinallyBlocks.length - 1]
			resultTry.catches = New TCompilerIrCatch[guarded.catches.length]
			For Local catchIndex:Int = 0 Until guarded.catches.length
				Local guardedCatch:TBoundCatchClause = guarded.catches[catchIndex]
				Local resultCatch:TCompilerIrCatch = New TCompilerIrCatch
				resultCatch.source = SourceOf(guardedCatch.syntax)
				resultCatch.parameterSymbolId = RegisterSymbol(guardedCatch.parameter, "catch")
				resultCatch.parameterName = guardedCatch.parameter.name
				resultCatch.parameterType = TypeName(guardedCatch.parameter.declaredType)
				If IsStringType(guardedCatch.parameter.declaredType) Then
					resultCatch.catchKind = IR_CATCH_STRING
				Else If IsArrayType(guardedCatch.parameter.declaredType) Then
					resultCatch.catchKind = IR_CATCH_ARRAY
				Else If IsBuiltinObjectType(guardedCatch.parameter.declaredType) Then
					resultCatch.catchKind = IR_CATCH_OBJECT
				Else
					Local catchInterface:TCompilerIrInterface = InterfaceForType(guardedCatch.parameter.declaredType)
					Local catchClass:TCompilerIrClass = ClassForType(guardedCatch.parameter.declaredType)
					Local catchImportedClass:TCompilerIrImportedClass = ImportedClassForType(guardedCatch.parameter.declaredType)
					If catchInterface Then
						resultCatch.catchKind = IR_CATCH_INTERFACE
						resultCatch.interfaceId = catchInterface.interfaceId
					Else If catchClass Then
						resultCatch.catchKind = IR_CATCH_CLASS
						resultCatch.classId = catchClass.classId
					Else If catchImportedClass Then
						resultCatch.catchKind = IR_CATCH_CLASS
						resultCatch.importedClassId = catchImportedClass.importedClassId
					Else
						AddUnsupported("BMXC1213", TBccMessages.IrLoweringCatchTypeDowncastIdentityMissing(resultCatch.parameterType), guardedCatch.syntax)
						Return Null
					End If
				End If
				If guarded.finallyBody Then activeYieldExceptionFrameDepth :+ 1
				resultCatch.body = LowerBlock(guardedCatch.body)
				If guarded.finallyBody Then activeYieldExceptionFrameDepth :- 1
				Local catchCapturePlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByScope.ValueForKey(guardedCatch.parameter.containingScope))
				If catchCapturePlan Then
					Local catchValue:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
					catchValue.kind = IR_EXPRESSION_SYMBOL
					catchValue.semanticType = TypeName(guardedCatch.parameter.declaredType)
					catchValue.source = resultCatch.source
					catchValue.symbolId = resultCatch.parameterSymbolId
					catchValue.name = resultCatch.parameterName
					PrependCatchCaptureEnvironment(resultCatch.body, catchCapturePlan, guardedCatch.parameter, catchValue)
				End If
				resultTry.catches[catchIndex] = resultCatch
			Next
			If guarded.finallyBody Then activeReturnCleanupSteps = activeReturnCleanupSteps[..activeReturnCleanupSteps.length - 1]
			Return resultTry
		End If

		Local usingStatement:TBoundUsingStatement = TBoundUsingStatement(bound)
		If usingStatement Then
			Local resultUsing:TCompilerIrUsing = New TCompilerIrUsing
			resultUsing.kind = IR_STATEMENT_USING
			resultUsing.source = SourceOf(bound.syntax)
			resultUsing.usingId = "using" + nextUsingId
			nextUsingId :+ 1
			resultUsing.resources = New TCompilerIrUsingResource[usingStatement.resources.length]
			For Local resourceIndex:Int = 0 Until usingStatement.resources.length
				Local boundResource:TBoundVariableDeclarationStatement = usingStatement.resources[resourceIndex]
				Local resourceVariable:TCompilerIrVariableDeclaration = TCompilerIrVariableDeclaration(LowerStatement(boundResource))
				If Not resourceVariable Or boundResource.variables.length <> 1 Then
					AddUnsupported("BMXC1214", TBccMessages.IrLoweringUsingRequiresLoweredResourcePerDeclaration(), boundResource.syntax)
					Return Null
				End If
				Local resource:TCompilerIrUsingResource = New TCompilerIrUsingResource
				resource.variable = resourceVariable
				resource.initializer = resourceVariable.initializer
				resourceVariable.initializer = ManagedDefault(resourceVariable.semanticType, IR_MANAGED_REFERENCE_OBJECT, resourceVariable.source)
				resourceVariable.hasExplicitInitializer = False
				' A resource is assigned after setjmp and read on the longjmp
				' cleanup path. C requires it to be volatile for that value to
				' remain defined.
				resourceVariable.isVolatile = True
				Local resourceSymbol:TSymbol = boundResource.variables[0].symbol
				resource.closeCall = BuildUsingCloseCall(resourceSymbol, resourceVariable, bound.syntax)
				If Not resource.closeCall Then Return Null
				Local resourceReference:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
				resourceReference.kind = IR_EXPRESSION_SYMBOL
				resourceReference.semanticType = resourceVariable.semanticType
				resourceReference.source = resourceVariable.source
				resourceReference.symbolId = resourceVariable.symbolId
				resourceReference.name = resourceVariable.name
				resource.truth = New TCompilerIrManagedTruth
				TCompilerIrManagedTruth(resource.truth).kind = IR_EXPRESSION_MANAGED_TRUTH
				TCompilerIrManagedTruth(resource.truth).semanticType = "Int"
				TCompilerIrManagedTruth(resource.truth).source = resourceVariable.source
				TCompilerIrManagedTruth(resource.truth).operand = resourceReference
				TCompilerIrManagedTruth(resource.truth).managedKind = IR_MANAGED_REFERENCE_OBJECT
				resultUsing.resources[resourceIndex] = resource
			Next
			Local usingCleanupStep:TCompilerIrCleanupStep = New TCompilerIrCleanupStep
			usingCleanupStep.usingResources = resultUsing.resources
			activeReturnCleanupSteps :+ [usingCleanupStep]
			activeUsingBodyDepth :+ 1
			resultUsing.body = LowerBlock(usingStatement.body)
			activeUsingBodyDepth :- 1
			activeReturnCleanupSteps = activeReturnCleanupSteps[..activeReturnCleanupSteps.length - 1]
			Return resultUsing
		End If

		Local dataStatement:TBoundDataStatement = TBoundDataStatement(bound)
		If dataStatement Then
			If TDefDataStatementSyntax(bound.syntax) Then Return Null
			Local readSyntax:TReadDataStatementSyntax = TReadDataStatementSyntax(bound.syntax)
			If readSyntax Then
				Local operation:TDataReadOperation = analysis.model.DataReadOperation(readSyntax)
				If Not operation Then
					AddUnsupported("BMXC1222", TBccMessages.IrLoweringReadDataOperationMissing(), bound.syntax)
					Return Null
				End If
				Local resultRead:TCompilerIrDataRead = New TCompilerIrDataRead
				resultRead.kind = IR_STATEMENT_DATA_READ
				resultRead.source = SourceOf(bound.syntax)
				resultRead.targets = New TCompilerIrDataReadTarget[operation.targets.length]
				For Local index:Int = 0 Until operation.targets.length
					Local target:TDataReadTarget = operation.targets[index]
					Local irTarget:TCompilerIrDataReadTarget = New TCompilerIrDataReadTarget
					irTarget.source = SourceOf(target.syntax)
					irTarget.conversionKind = target.conversionKind
					irTarget.target = LowerExpression(target.expression)
					If Not irTarget.target Or Not IsAddressableExpression(irTarget.target) Then
						AddUnsupported("BMXC1222", TBccMessages.IrLoweringReadDataTargetNotAddressable(), target.syntax)
						Return Null
					End If
					resultRead.targets[index] = irTarget
				Next
				Return resultRead
			End If
		End If

		Local conditionalIf:TBoundIfStatement = TBoundIfStatement(bound)
		If conditionalIf Then
			Local resultIf:TCompilerIrIf = New TCompilerIrIf
			resultIf.kind = IR_STATEMENT_IF
			resultIf.source = SourceOf(bound.syntax)
			resultIf.condition = LowerCondition(conditionalIf.condition)
			resultIf.thenBody = LowerBlock(conditionalIf.thenBody)
			resultIf.elseIfClauses = New TCompilerIrConditionalClause[conditionalIf.elseIfClauses.length]
			For Local index:Int = 0 Until conditionalIf.elseIfClauses.length
				Local boundClause:TBoundConditionalClause = conditionalIf.elseIfClauses[index]
				Local clause:TCompilerIrConditionalClause = New TCompilerIrConditionalClause
				If boundClause Then
					clause.source = SourceOf(boundClause.syntax)
					clause.condition = LowerCondition(boundClause.condition)
					clause.body = LowerBlock(boundClause.body)
				End If
				resultIf.elseIfClauses[index] = clause
			Next
			If conditionalIf.elseBody Then resultIf.elseBody = LowerBlock(conditionalIf.elseBody)
			Return resultIf
		End If

		Local whileStatement:TBoundWhileStatement = TBoundWhileStatement(bound)
		If whileStatement Then
			Local resultWhile:TCompilerIrWhile = New TCompilerIrWhile
			resultWhile.kind = IR_STATEMENT_WHILE
			resultWhile.source = SourceOf(bound.syntax)
			resultWhile.loopId = NewLoopId()
			resultWhile.sourceLabel = LoopLabel(bound.syntax)
			resultWhile.condition = LowerCondition(whileStatement.condition)
			Local previousLoop:TCompilerLoopLoweringContext = currentLoop
			currentLoop = BeginLoopContext(previousLoop, resultWhile.loopId, resultWhile.sourceLabel, resultWhile)
			resultWhile.body = LowerBlock(whileStatement.body)
			currentLoop = previousLoop
			PrependIterationCaptureEnvironment(resultWhile.body, TCompilerClosureCapturePlan(closureCapturePlansByScope.ValueForKey(analysis.model.ScopeFor(bound.syntax))))
			Return resultWhile
		End If

		Local repeatStatement:TBoundRepeatStatement = TBoundRepeatStatement(bound)
		If repeatStatement Then
			Local resultRepeat:TCompilerIrRepeat = New TCompilerIrRepeat
			resultRepeat.kind = IR_STATEMENT_REPEAT
			resultRepeat.source = SourceOf(bound.syntax)
			resultRepeat.loopId = NewLoopId()
			resultRepeat.sourceLabel = LoopLabel(bound.syntax)
			resultRepeat.isForever = repeatStatement.isForever
			Local previousLoop:TCompilerLoopLoweringContext = currentLoop
			currentLoop = BeginLoopContext(previousLoop, resultRepeat.loopId, resultRepeat.sourceLabel, resultRepeat)
			resultRepeat.body = LowerBlock(repeatStatement.body)
			currentLoop = previousLoop
			PrependIterationCaptureEnvironment(resultRepeat.body, TCompilerClosureCapturePlan(closureCapturePlansByScope.ValueForKey(analysis.model.ScopeFor(bound.syntax))))
			If Not resultRepeat.isForever Then resultRepeat.condition = LowerCondition(repeatStatement.condition)
			Return resultRepeat
		End If

		Local forStatement:TBoundForStatement = TBoundForStatement(bound)
		If forStatement Then
			If forStatement.isEachIn Then
				If forStatement.iteration And (forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_OBJECT_ENUMERATOR Or forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_ITERABLE Or forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_ITERATOR) Then
					Local objectVariableType:TSemanticType
					If forStatement.loopVariable Then objectVariableType = forStatement.loopVariable.declaredType Else If forStatement.target Then objectVariableType = forStatement.target.semanticType
					Local legacyObjectElements:Int = forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_OBJECT_ENUMERATOR And IsBuiltinObjectType(forStatement.iteration.elementType)
					If Not IsSupportedValueType(forStatement.iteration.elementType) Or Not objectVariableType Or (legacyObjectElements And Not IsObjectReferenceType(objectVariableType) And Not IsStringType(objectVariableType)) Or (Not legacyObjectElements And TypeName(objectVariableType).ToLower() <> TypeName(forStatement.iteration.elementType).ToLower()) Then
						AddUnsupported("BMXC1020", TBccMessages.IrLoweringObjectIteratorEachInLoopVariableUnsupported(), bound.syntax)
						Return Null
					End If
					If Not IsLoweredEachInReceiver(forStatement.collection.semanticType) Or Not IsLoweredEachInReceiver(forStatement.iteration.iteratorType) Then
						AddUnsupported("BMXC1020", TBccMessages.IrLoweringObjectIteratorEachInReceiverUnsupported(), bound.syntax)
						Return Null
					End If
					Local resultObjectEach:TCompilerIrForEachObject = New TCompilerIrForEachObject
					resultObjectEach.kind = IR_STATEMENT_FOR_EACH_OBJECT
					resultObjectEach.source = SourceOf(bound.syntax)
					resultObjectEach.loopId = NewLoopId()
					resultObjectEach.sourceLabel = LoopLabel(bound.syntax)
					resultObjectEach.protocolKind = forStatement.iteration.protocolKind
					resultObjectEach.variableType = TypeName(objectVariableType)
					resultObjectEach.collectionType = TypeName(forStatement.collection.semanticType)
					resultObjectEach.iteratorType = TypeName(forStatement.iteration.iteratorType)
					resultObjectEach.elementType = TypeName(forStatement.iteration.elementType)
					If forStatement.loopVariable Then
						resultObjectEach.declaresVariable = True
						resultObjectEach.variableSymbolId = RegisterSymbol(forStatement.loopVariable, "v")
						resultObjectEach.variableName = forStatement.loopVariable.name
						Local objectTarget:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
						objectTarget.kind = IR_EXPRESSION_SYMBOL
						objectTarget.source = SourceOf(bound.syntax)
						objectTarget.semanticType = resultObjectEach.variableType
						objectTarget.symbolId = resultObjectEach.variableSymbolId
						objectTarget.name = resultObjectEach.variableName
						resultObjectEach.target = objectTarget
					Else
						resultObjectEach.target = LowerAddressableExpression(forStatement.target)
						If Not resultObjectEach.target Or Not IsAddressableExpression(resultObjectEach.target) Then
							AddUnsupported("BMXC1020", TBccMessages.IrLoweringObjectIteratorEachInTargetNotAddressable(), bound.syntax)
							Return Null
						End If
					End If
					resultObjectEach.collection = LowerExpression(forStatement.collection)
					resultObjectEach.collectionTemporaryId = NewTemporaryId()
					resultObjectEach.iteratorTemporaryId = NewTemporaryId()
					resultObjectEach.elementTemporaryId = NewTemporaryId()
					Local collectionReference:TCompilerIrSymbolReference = TemporaryIrReference(resultObjectEach.collectionTemporaryId, resultObjectEach.collectionType, "collection", bound.syntax)
					Local iteratorReference:TCompilerIrSymbolReference = TemporaryIrReference(resultObjectEach.iteratorTemporaryId, resultObjectEach.iteratorType, "iterator", bound.syntax)
					If forStatement.iteration.protocolKind = EACH_IN_PROTOCOL_ITERATOR Then
						resultObjectEach.iteratorInitializer = collectionReference
					Else
						resultObjectEach.iteratorInitializer = LowerEachInMethodCall(forStatement.iteration.iteratorFactory, collectionReference, forStatement.collection.semanticType, bound.syntax)
					End If
					resultObjectEach.advance = LowerEachInMethodCall(forStatement.iteration.advance, iteratorReference, forStatement.iteration.iteratorType, bound.syntax)
					resultObjectEach.current = LowerEachInMethodCall(forStatement.iteration.current, iteratorReference, forStatement.iteration.iteratorType, bound.syntax)
					If Not resultObjectEach.iteratorInitializer Or Not resultObjectEach.advance Or Not resultObjectEach.current Then Return Null
					resultObjectEach.iteratorCleanup = BuildIteratorCleanup(iteratorReference, bound.syntax)
					Local elementReference:TCompilerIrSymbolReference = TemporaryIrReference(resultObjectEach.elementTemporaryId, resultObjectEach.elementType, "element", bound.syntax)
					resultObjectEach.elementValue = elementReference
					If legacyObjectElements Then
						If IsStringType(objectVariableType) Then
							resultObjectEach.filtersStringObjects = True
							Local stringCast:TCompilerIrObjectStringCast = New TCompilerIrObjectStringCast
							stringCast.kind = IR_EXPRESSION_OBJECT_STRING_CAST
							stringCast.source = SourceOf(bound.syntax)
							stringCast.semanticType = resultObjectEach.variableType
							stringCast.operand = elementReference
							resultObjectEach.elementValue = stringCast
						Else
							resultObjectEach.filtersNullObjects = True
						End If
						If Not IsBuiltinObjectType(objectVariableType) And Not IsStringType(objectVariableType) Then
							Local targetInterface:TCompilerIrInterface = InterfaceForType(objectVariableType)
							If targetInterface Then
								Local interfaceCast:TCompilerIrInterfaceCast = New TCompilerIrInterfaceCast
								interfaceCast.kind = IR_EXPRESSION_INTERFACE_CAST
								interfaceCast.source = SourceOf(bound.syntax)
								interfaceCast.semanticType = resultObjectEach.variableType
								interfaceCast.interfaceId = targetInterface.interfaceId
								interfaceCast.operand = elementReference
								resultObjectEach.elementValue = interfaceCast
							Else
								Local sourceClass:TCompilerIrClass = ClassForType(objectVariableType)
								Local importedClass:TCompilerIrImportedClass = ImportedClassForType(objectVariableType)
								If Not sourceClass And Not importedClass Then
									AddUnsupported("BMXC1020", TBccMessages.IrLoweringLegacyObjectEnumeratorCastIdentityMissing(), bound.syntax)
									Return Null
								End If
								Local objectCast:TCompilerIrObjectCast = New TCompilerIrObjectCast
								objectCast.kind = IR_EXPRESSION_OBJECT_CAST
								objectCast.source = SourceOf(bound.syntax)
								objectCast.semanticType = resultObjectEach.variableType
								If sourceClass Then objectCast.classId = sourceClass.classId Else objectCast.importedClassId = importedClass.importedClassId
								objectCast.operand = elementReference
								resultObjectEach.elementValue = objectCast
							End If
						End If
					End If
					Local previousObjectLoop:TCompilerLoopLoweringContext = currentLoop
					currentLoop = BeginLoopContext(previousObjectLoop, resultObjectEach.loopId, resultObjectEach.sourceLabel, resultObjectEach)
					If resultObjectEach.iteratorCleanup Then
						Local iteratorCleanupStep:TCompilerIrCleanupStep = New TCompilerIrCleanupStep
						iteratorCleanupStep.usingResources = [resultObjectEach.iteratorCleanup]
						activeReturnCleanupSteps :+ [iteratorCleanupStep]
						currentLoop.continueCleanupDepth = activeReturnCleanupSteps.length
					End If
					resultObjectEach.body = LowerBlock(forStatement.body)
					If resultObjectEach.iteratorCleanup Then activeReturnCleanupSteps = activeReturnCleanupSteps[..activeReturnCleanupSteps.length - 1]
					currentLoop = previousObjectLoop
					Local objectIterationPlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByScope.ValueForKey(analysis.model.ScopeFor(bound.syntax)))
					Local objectHeaderValue:TCompilerIrExpression
					If forStatement.loopVariable Then objectHeaderValue = DirectSymbolReference(forStatement.loopVariable, resultObjectEach.source)
					PrependIterationCaptureEnvironment(resultObjectEach.body, objectIterationPlan, forStatement.loopVariable, objectHeaderValue)
					Return resultObjectEach
				End If
				Local staticCollectionType:TStaticArraySemanticType
				If forStatement.collection Then staticCollectionType = StaticArrayTypeOf(forStatement.collection)
				If staticCollectionType Then
					If Not IsSupportedStaticArrayType(staticCollectionType) Then
						AddUnsupported("BMXC1019", TBccMessages.IrLoweringStaticArrayEachInElementTypeUnsupported(), bound.syntax)
						Return Null
					End If
					Local staticVariableType:TSemanticType
					If forStatement.loopVariable Then staticVariableType = forStatement.loopVariable.declaredType Else If forStatement.target Then staticVariableType = forStatement.target.semanticType
					If Not IsSupportedStaticArrayEachInConversion(staticCollectionType.elementType, staticVariableType) Then
						AddUnsupported("BMXC1019", TBccMessages.IrLoweringStaticArrayEachInLoopVariableTypeUnsupported(), bound.syntax)
						Return Null
					End If
					Local resultStaticEach:TCompilerIrForEachStaticArray = New TCompilerIrForEachStaticArray
					resultStaticEach.kind = IR_STATEMENT_FOR_EACH_STATIC_ARRAY
					resultStaticEach.source = SourceOf(bound.syntax)
					resultStaticEach.loopId = NewLoopId()
					resultStaticEach.sourceLabel = LoopLabel(bound.syntax)
					resultStaticEach.variableType = TypeName(staticVariableType)
					resultStaticEach.elementType = TypeName(staticCollectionType.elementType)
					Local staticEachStruct:TCompilerIrStruct = StructForType(staticCollectionType.elementType)
					Local staticEachImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(staticCollectionType.elementType)
					If staticEachStruct Then resultStaticEach.elementStructId = staticEachStruct.structId
					If staticEachImportedStruct Then resultStaticEach.elementImportedStructId = staticEachImportedStruct.importedStructId
					resultStaticEach.length = staticCollectionType.length
					If forStatement.loopVariable Then
						resultStaticEach.declaresVariable = True
						resultStaticEach.variableSymbolId = RegisterSymbol(forStatement.loopVariable, "v")
						resultStaticEach.variableName = forStatement.loopVariable.name
						Local staticTarget:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
						staticTarget.kind = IR_EXPRESSION_SYMBOL
						staticTarget.source = SourceOf(bound.syntax)
						staticTarget.semanticType = resultStaticEach.variableType
						staticTarget.symbolId = resultStaticEach.variableSymbolId
						staticTarget.name = resultStaticEach.variableName
						resultStaticEach.target = staticTarget
					Else
						resultStaticEach.target = LowerAddressableExpression(forStatement.target)
						If Not resultStaticEach.target Or Not IsAddressableExpression(resultStaticEach.target) Then
							AddUnsupported("BMXC1019", TBccMessages.IrLoweringStaticArrayEachInTargetNotAddressable(), bound.syntax)
							Return Null
						End If
					End If
					resultStaticEach.collection = LowerExpression(forStatement.collection)
					resultStaticEach.collectionTemporaryId = NewTemporaryId()
					resultStaticEach.indexTemporaryId = NewTemporaryId()
					resultStaticEach.elementTemporaryId = NewTemporaryId()
					Local previousStaticLoop:TCompilerLoopLoweringContext = currentLoop
					currentLoop = BeginLoopContext(previousStaticLoop, resultStaticEach.loopId, resultStaticEach.sourceLabel, resultStaticEach)
					resultStaticEach.body = LowerBlock(forStatement.body)
					currentLoop = previousStaticLoop
					Local staticIterationPlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByScope.ValueForKey(analysis.model.ScopeFor(bound.syntax)))
					Local staticHeaderValue:TCompilerIrExpression
					If forStatement.loopVariable Then staticHeaderValue = DirectSymbolReference(forStatement.loopVariable, resultStaticEach.source)
					PrependIterationCaptureEnvironment(resultStaticEach.body, staticIterationPlan, forStatement.loopVariable, staticHeaderValue)
					Return resultStaticEach
				End If
				If forStatement.collection And IsStringType(forStatement.collection.semanticType) Then
					Local stringVariableType:TSemanticType
					If forStatement.loopVariable Then stringVariableType = forStatement.loopVariable.declaredType Else If forStatement.target Then stringVariableType = forStatement.target.semanticType
					If Not IsNumericType(stringVariableType) Then
						AddUnsupported("BMXC1018", TBccMessages.IrLoweringStringEachInRequiresNumericLoopVariable(), bound.syntax)
						Return Null
					End If
					Local resultStringEach:TCompilerIrForEachString = New TCompilerIrForEachString
					resultStringEach.kind = IR_STATEMENT_FOR_EACH_STRING
					resultStringEach.source = SourceOf(bound.syntax)
					resultStringEach.loopId = NewLoopId()
					resultStringEach.sourceLabel = LoopLabel(bound.syntax)
					resultStringEach.variableType = TypeName(stringVariableType)
					If forStatement.loopVariable Then
						resultStringEach.declaresVariable = True
						resultStringEach.variableSymbolId = RegisterSymbol(forStatement.loopVariable, "v")
						resultStringEach.variableName = forStatement.loopVariable.name
						Local stringTarget:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
						stringTarget.kind = IR_EXPRESSION_SYMBOL
						stringTarget.source = SourceOf(bound.syntax)
						stringTarget.semanticType = resultStringEach.variableType
						stringTarget.symbolId = resultStringEach.variableSymbolId
						stringTarget.name = resultStringEach.variableName
						resultStringEach.target = stringTarget
					Else
						resultStringEach.target = LowerAddressableExpression(forStatement.target)
						If Not resultStringEach.target Or Not IsAddressableExpression(resultStringEach.target) Then
							AddUnsupported("BMXC1018", TBccMessages.IrLoweringStringEachInTargetNotAddressable(), bound.syntax)
							Return Null
						End If
					End If
					resultStringEach.collection = LowerExpression(forStatement.collection)
					resultStringEach.collectionTemporaryId = NewTemporaryId()
					resultStringEach.indexTemporaryId = NewTemporaryId()
					resultStringEach.elementTemporaryId = NewTemporaryId()
					Local previousStringLoop:TCompilerLoopLoweringContext = currentLoop
					currentLoop = BeginLoopContext(previousStringLoop, resultStringEach.loopId, resultStringEach.sourceLabel, resultStringEach)
					resultStringEach.body = LowerBlock(forStatement.body)
					currentLoop = previousStringLoop
					Local stringIterationPlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByScope.ValueForKey(analysis.model.ScopeFor(bound.syntax)))
					Local stringHeaderValue:TCompilerIrExpression
					If forStatement.loopVariable Then stringHeaderValue = DirectSymbolReference(forStatement.loopVariable, resultStringEach.source)
					PrependIterationCaptureEnvironment(resultStringEach.body, stringIterationPlan, forStatement.loopVariable, stringHeaderValue)
					Return resultStringEach
				End If
				Local collectionType:TArraySemanticType
				If forStatement.collection Then collectionType = TArraySemanticType(forStatement.collection.semanticType)
				If Not collectionType Or collectionType.rank <= 0 Or Not IsSupportedArrayElementType(collectionType.elementType) Then
					AddUnsupported("BMXC1008", TBccMessages.IrLoweringEachInRequiresSupportedManagedArray(), bound.syntax)
					Return Null
				End If
				Local variableType:TSemanticType
				If forStatement.loopVariable Then variableType = forStatement.loopVariable.declaredType Else If forStatement.target Then variableType = forStatement.target.semanticType
				Local objectElements:Int = IsObjectReferenceType(collectionType.elementType)
				Local legacyObjectAdaptation:Int = objectElements And variableType And IsBuiltinObjectType(collectionType.elementType) And (IsStringType(variableType) Or IsObjectReferenceType(variableType))
				If objectElements And variableType And Not legacyObjectAdaptation Then
					Local objectConversion:TConversion = TConversionClassifier.Create(analysis.model).ClassifyExplicit(collectionType.elementType, variableType)
					legacyObjectAdaptation = objectConversion And objectConversion.Exists()
				End If
				Local elementAssignment:TConversion
				If variableType And Not objectElements Then elementAssignment = TConversionClassifier.Create(analysis.model).ClassifyAssignmentExpression(Null, collectionType.elementType, variableType)
				If Not variableType Or (objectElements And Not legacyObjectAdaptation) Or (Not objectElements And (Not elementAssignment Or Not elementAssignment.Exists())) Then
					AddUnsupported("BMXC1017", TBccMessages.IrLoweringArrayEachInElementTypeMismatch(TypeName(collectionType.elementType), TypeName(variableType)), bound.syntax)
					Return Null
				End If
				Local resultEach:TCompilerIrForEachArray = New TCompilerIrForEachArray
				resultEach.kind = IR_STATEMENT_FOR_EACH_ARRAY
				resultEach.source = SourceOf(bound.syntax)
				resultEach.loopId = NewLoopId()
				resultEach.sourceLabel = LoopLabel(bound.syntax)
				resultEach.variableType = TypeName(variableType)
				resultEach.elementType = TypeName(collectionType.elementType)
				If forStatement.loopVariable Then
					resultEach.declaresVariable = True
					resultEach.variableSymbolId = RegisterSymbol(forStatement.loopVariable, "v")
					resultEach.variableName = forStatement.loopVariable.name
					Local target:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
					target.kind = IR_EXPRESSION_SYMBOL
					target.source = SourceOf(bound.syntax)
					target.semanticType = resultEach.variableType
					target.symbolId = resultEach.variableSymbolId
					target.name = resultEach.variableName
					resultEach.target = target
				Else
					resultEach.target = LowerAddressableExpression(forStatement.target)
					If Not resultEach.target Or Not IsAddressableExpression(resultEach.target) Then
						AddUnsupported("BMXC1017", TBccMessages.IrLoweringArrayEachInTargetNotAddressable(), bound.syntax)
						Return Null
					End If
				End If
				resultEach.collection = LowerExpression(forStatement.collection)
				resultEach.collectionTemporaryId = NewTemporaryId()
				resultEach.indexTemporaryId = NewTemporaryId()
				resultEach.elementTemporaryId = NewTemporaryId()
				Local elementReference:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
				elementReference.kind = IR_EXPRESSION_SYMBOL
				elementReference.source = SourceOf(bound.syntax)
				elementReference.semanticType = resultEach.elementType
				elementReference.symbolId = resultEach.elementTemporaryId
				elementReference.name = "element"
				resultEach.elementValue = elementReference
				If objectElements Then
					resultEach.filtersNullObjects = Not IsStringType(variableType)
					If IsStringType(variableType) Then
						resultEach.filtersStringObjects = True
						Local stringCast:TCompilerIrObjectStringCast = New TCompilerIrObjectStringCast
						stringCast.kind = IR_EXPRESSION_OBJECT_STRING_CAST
						stringCast.source = SourceOf(bound.syntax)
						stringCast.semanticType = resultEach.variableType
						stringCast.operand = elementReference
						resultEach.elementValue = stringCast
					Else If IsBuiltinObjectType(variableType) And Not TGenericRoutineInference.SameType(collectionType.elementType, variableType) Then
						' A typed managed array retains concrete pointer storage in C. Iterating
						' it through Object is a semantic reference conversion, not a C pointer
						' identity, so keep the upcast explicit in typed IR.
						Local objectUpcast:TCompilerIrConversion = New TCompilerIrConversion
						objectUpcast.kind = IR_EXPRESSION_CONVERSION
						objectUpcast.source = SourceOf(bound.syntax)
						objectUpcast.semanticType = resultEach.variableType
						objectUpcast.conversionKind = CONVERSION_REFERENCE
						objectUpcast.implicitConversion = True
						objectUpcast.operand = elementReference
						resultEach.elementValue = objectUpcast
					Else If Not IsBuiltinObjectType(variableType) Then
						Local targetInterface:TCompilerIrInterface = InterfaceForType(variableType)
						If targetInterface Then
							Local interfaceCast:TCompilerIrInterfaceCast = New TCompilerIrInterfaceCast
							interfaceCast.kind = IR_EXPRESSION_INTERFACE_CAST
							interfaceCast.source = SourceOf(bound.syntax)
							interfaceCast.semanticType = resultEach.variableType
							interfaceCast.interfaceId = targetInterface.interfaceId
							interfaceCast.operand = elementReference
							resultEach.elementValue = interfaceCast
						Else
							Local sourceClass:TCompilerIrClass = ClassForType(variableType)
							Local importedClass:TCompilerIrImportedClass = ImportedClassForType(variableType)
							If Not sourceClass And Not importedClass Then
								AddUnsupported("BMXC1016", TBccMessages.IrLoweringObjectArrayEachInCastIdentityMissing(), bound.syntax)
								Return Null
							End If
							Local objectCast:TCompilerIrObjectCast = New TCompilerIrObjectCast
							objectCast.kind = IR_EXPRESSION_OBJECT_CAST
							objectCast.source = SourceOf(bound.syntax)
							objectCast.semanticType = resultEach.variableType
							If sourceClass Then objectCast.classId = sourceClass.classId Else objectCast.importedClassId = importedClass.importedClassId
							objectCast.operand = elementReference
							resultEach.elementValue = objectCast
						End If
					End If
				Else If elementAssignment And elementAssignment.kind <> CONVERSION_IDENTITY Then
					Local convertedElement:TCompilerIrConversion = New TCompilerIrConversion
					convertedElement.kind = IR_EXPRESSION_CONVERSION
					convertedElement.source = SourceOf(bound.syntax)
					convertedElement.semanticType = resultEach.variableType
					convertedElement.conversionKind = elementAssignment.kind
					convertedElement.implicitConversion = True
					convertedElement.operand = elementReference
					resultEach.elementValue = convertedElement
				End If
				Local previousLoop:TCompilerLoopLoweringContext = currentLoop
				currentLoop = BeginLoopContext(previousLoop, resultEach.loopId, resultEach.sourceLabel, resultEach)
				resultEach.body = LowerBlock(forStatement.body)
				currentLoop = previousLoop
				Local arrayIterationPlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByScope.ValueForKey(analysis.model.ScopeFor(bound.syntax)))
				Local arrayHeaderValue:TCompilerIrExpression
				If forStatement.loopVariable Then arrayHeaderValue = DirectSymbolReference(forStatement.loopVariable, resultEach.source)
				PrependIterationCaptureEnvironment(resultEach.body, arrayIterationPlan, forStatement.loopVariable, arrayHeaderValue)
				Return resultEach
			End If
			Local syntax:TForStatementSyntax = TForStatementSyntax(bound.syntax)
			Local variableType:TSemanticType
			If forStatement.loopVariable Then variableType = forStatement.loopVariable.declaredType Else If forStatement.target Then variableType = forStatement.target.semanticType
			If Not IsNumericType(variableType) Or Not forStatement.initialValue Or Not IsNumericType(forStatement.initialValue.semanticType) Or Not forStatement.limit Or Not IsNumericType(forStatement.limit.semanticType) Or (forStatement.stepExpression And Not IsNumericType(forStatement.stepExpression.semanticType)) Then
				AddUnsupported("BMXC1009", TBccMessages.IrLoweringRangeForRequiresNumericTypes(), bound.syntax)
				Return Null
			End If
			Local resultFor:TCompilerIrForRange = New TCompilerIrForRange
			resultFor.kind = IR_STATEMENT_FOR_RANGE
			resultFor.source = SourceOf(bound.syntax)
			resultFor.loopId = NewLoopId()
			resultFor.sourceLabel = LoopLabel(bound.syntax)
			resultFor.variableType = TypeName(variableType)
			If forStatement.loopVariable Then
				resultFor.declaresVariable = True
				resultFor.variableSymbolId = RegisterSymbol(forStatement.loopVariable, "v")
				resultFor.variableName = forStatement.loopVariable.name
				Local target:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
				target.kind = IR_EXPRESSION_SYMBOL
				target.source = SourceOf(bound.syntax)
				target.semanticType = resultFor.variableType
				target.symbolId = resultFor.variableSymbolId
				target.name = resultFor.variableName
				resultFor.target = target
			Else
				resultFor.target = LowerAddressableExpression(forStatement.target)
				If Not resultFor.target Or Not IsAddressableExpression(resultFor.target) Then
					AddUnsupported("BMXC1009", TBccMessages.IrLoweringRangeForTargetNotAddressable(), bound.syntax)
					Return Null
				End If
			End If
			resultFor.initialValue = LowerExpression(forStatement.initialValue)
			resultFor.limit = LowerExpression(forStatement.limit)
			If forStatement.stepExpression Then
				resultFor.stepExpression = LowerExpression(forStatement.stepExpression)
				Local unaryStep:TBoundUnaryExpression = TBoundUnaryExpression(forStatement.stepExpression)
				resultFor.descending = unaryStep And unaryStep.operatorText = "-"
			Else
				Local defaultStep:TCompilerIrLiteral = New TCompilerIrLiteral
				defaultStep.kind = IR_EXPRESSION_LITERAL
				defaultStep.source = SourceOf(bound.syntax)
				defaultStep.semanticType = resultFor.variableType
				defaultStep.text = "1"
				resultFor.stepExpression = defaultStep
			End If
			If syntax And syntax.header And syntax.header.rangeToken Then resultFor.inclusiveLimit = syntax.header.rangeToken.text.ToLower() = "to"
			Local previousLoop:TCompilerLoopLoweringContext = currentLoop
			currentLoop = BeginLoopContext(previousLoop, resultFor.loopId, resultFor.sourceLabel, resultFor)
			resultFor.body = LowerBlock(forStatement.body)
			currentLoop = previousLoop
			Local rangeIterationPlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByScope.ValueForKey(analysis.model.ScopeFor(bound.syntax)))
			Local rangeHeaderValue:TCompilerIrExpression
			If forStatement.loopVariable Then rangeHeaderValue = DirectSymbolReference(forStatement.loopVariable, resultFor.source)
			PrependIterationCaptureEnvironment(resultFor.body, rangeIterationPlan, forStatement.loopVariable, rangeHeaderValue)
			If forStatement.loopVariable And rangeIterationPlan And rangeIterationPlan.fieldsBySymbol.Contains(forStatement.loopVariable) Then
				resultFor.iterationCopyBack = New TCompilerIrAssignment
				resultFor.iterationCopyBack.kind = IR_STATEMENT_ASSIGNMENT
				resultFor.iterationCopyBack.source = resultFor.source
				resultFor.iterationCopyBack.target = rangeHeaderValue
				resultFor.iterationCopyBack.value = CaptureFieldAccess(rangeIterationPlan, forStatement.loopVariable, forStatement.loopVariable.declaredType, resultFor.source)
			End If
			Return resultFor
		End If

		Local flow:TBoundFlowStatement = TBoundFlowStatement(bound)
		If flow Then
			If TEndStatementSyntax(bound.syntax) Then
				Local resultEnd:TCompilerIrApplicationEnd = New TCompilerIrApplicationEnd
				resultEnd.kind = IR_STATEMENT_APPLICATION_END
				resultEnd.source = SourceOf(bound.syntax)
				Return resultEnd
			End If
			Local restoreSyntax:TRestoreDataStatementSyntax = TRestoreDataStatementSyntax(bound.syntax)
			If restoreSyntax Then
				Local binding:TDataRestoreBinding = analysis.model.ResolvedDataRestore(restoreSyntax)
				If Not binding Then
					AddUnsupported("BMXC1223", TBccMessages.IrLoweringRestoreDataLabelMissing(), bound.syntax)
					Return Null
				End If
				Local resultRestore:TCompilerIrDataRestore = New TCompilerIrDataRestore
				resultRestore.kind = IR_STATEMENT_DATA_RESTORE
				resultRestore.source = SourceOf(bound.syntax)
				resultRestore.itemIndex = binding.itemIndex
				Return resultRestore
			End If
			Local controlKind:Int
			Local labelExpression:TExpressionSyntax
			Local exited:TExitStatementSyntax = TExitStatementSyntax(bound.syntax)
			If exited Then
				controlKind = IR_LOOP_CONTROL_EXIT
				labelExpression = exited.label
			Else
				Local continued:TContinueStatementSyntax = TContinueStatementSyntax(bound.syntax)
				If continued Then
					controlKind = IR_LOOP_CONTROL_CONTINUE
					labelExpression = continued.label
				End If
			End If
			If controlKind Then
				Local target:TCompilerLoopLoweringContext = ResolveLoopContext(labelExpression)
				If Not target Then
					AddUnsupported("BMXC1007", TBccMessages.IrLoweringLoopControlTargetMissing(), bound.syntax)
					Return Null
				End If
				MarkLoopControl(target, controlKind)
				Local resultControl:TCompilerIrLoopControl = New TCompilerIrLoopControl
				resultControl.kind = IR_STATEMENT_LOOP_CONTROL
				resultControl.source = SourceOf(bound.syntax)
				resultControl.controlKind = controlKind
				resultControl.targetLoopId = target.loopId
				Local targetCleanupDepth:Int = target.cleanupDepth
				If controlKind = IR_LOOP_CONTROL_CONTINUE Then targetCleanupDepth = target.continueCleanupDepth
				resultControl.cleanupSteps = CopyActiveCleanupStepsUntil(targetCleanupDepth)
				Return resultControl
			End If
		End If

		AddUnsupported("BMXC1006", TBccMessages.IrLoweringBoundStatementKindUnsupported(bound.boundKind), bound.syntax)
		Return Null
	End Method

	Method LowerDeclaredArrayAllocation:TCompilerIrExpression(variable:TBoundVariable, syntax:TSyntaxNode)
		Local arrayType:TArraySemanticType = TArraySemanticType(variable.symbol.declaredType)
		If Not arrayType Or arrayType.rank <= 0 Or variable.arrayDimensions.length <> arrayType.rank Then
			AddUnsupported("BMXC1134", TBccMessages.IrLoweringHeapArrayAllocationRankMismatch(), syntax)
			Return Null
		End If
		If Not IsSupportedArrayElementType(arrayType.elementType) Then
			AddUnsupported("BMXC1132", TBccMessages.IrLoweringArrayElementTypeUnsupported(TypeName(arrayType.elementType)), syntax)
			Return Null
		End If
		Local arrayNew:TCompilerIrArrayNew = New TCompilerIrArrayNew
		arrayNew.kind = IR_EXPRESSION_ARRAY_NEW
		arrayNew.semanticType = TypeName(arrayType)
		arrayNew.source = SourceOf(syntax)
		arrayNew.elementType = TypeName(arrayType.elementType)
		arrayNew.elementEncoding = ArrayElementEncoding(arrayType.elementType)
		Local arrayEnum:TCompilerIrEnum = EnumForType(arrayType.elementType)
		If arrayEnum Then arrayNew.enumId = arrayEnum.enumId
		Local arrayStruct:TCompilerIrStruct = StructForType(arrayType.elementType)
		Local arrayImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(arrayType.elementType)
		If arrayStruct Then
			arrayNew.structId = arrayStruct.structId
			arrayStruct.arrayInitializerRequired = True
		End If
		If arrayImportedStruct Then arrayNew.importedStructId = arrayImportedStruct.importedStructId
		arrayNew.rank = arrayType.rank
		arrayNew.dimensions = New TCompilerIrExpression[variable.arrayDimensions.length]
		For Local dimensionIndex:Int = 0 Until variable.arrayDimensions.length
			arrayNew.dimensions[dimensionIndex] = LowerExpression(variable.arrayDimensions[dimensionIndex])
			If Not arrayNew.dimensions[dimensionIndex] Then Return Null
		Next
		Return arrayNew
	End Method

	Function SupportedCompoundAssignmentOperator:Int(operatorText:String)
		Select operatorText.ToLower()
			Case ":+", ":-", ":*", ":/", ":&", ":|", ":~~", ":shl", ":shr", ":sar", ":mod"
				Return True
		End Select
		Return False
	End Function

	Method NewLoopId:String()
		Local result:String = "loop" + nextLoopId
		nextLoopId :+ 1
		Return result
	End Method

	Function LoopLabel:String(syntax:TSyntaxNode)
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

	Method BeginLoopContext:TCompilerLoopLoweringContext(parent:TCompilerLoopLoweringContext, loopId:String, sourceLabel:String, owner:TCompilerIrStatement)
		Local context:TCompilerLoopLoweringContext = New TCompilerLoopLoweringContext
		context.parent = parent
		context.loopId = loopId
		context.sourceLabel = sourceLabel
		context.owner = owner
		context.usingDepth = activeUsingBodyDepth
		context.tryDepth = activeTryBodyDepth
		context.cleanupDepth = activeReturnCleanupSteps.length
		context.continueCleanupDepth = context.cleanupDepth
		Return context
	End Method

	Method CopyActiveReturnCleanupSteps:TCompilerIrCleanupStep[]()
		Local steps:TCompilerIrCleanupStep[] = New TCompilerIrCleanupStep[activeReturnCleanupSteps.length]
		Local outputIndex:Int
		For Local index:Int = activeReturnCleanupSteps.length - 1 To 0 Step -1
			steps[outputIndex] = activeReturnCleanupSteps[index]
			outputIndex :+ 1
		Next
		Return steps
	End Method

	Method CopyActiveCleanupStepsUntil:TCompilerIrCleanupStep[](cleanupDepth:Int)
		If cleanupDepth < 0 Then cleanupDepth = 0
		If cleanupDepth > activeReturnCleanupSteps.length Then cleanupDepth = activeReturnCleanupSteps.length
		Local steps:TCompilerIrCleanupStep[] = New TCompilerIrCleanupStep[activeReturnCleanupSteps.length - cleanupDepth]
		Local outputIndex:Int
		For Local index:Int = activeReturnCleanupSteps.length - 1 To cleanupDepth Step -1
			steps[outputIndex] = activeReturnCleanupSteps[index]
			outputIndex :+ 1
		Next
		Return steps
	End Method

	Method ResolveLoopContext:TCompilerLoopLoweringContext(labelExpression:TExpressionSyntax)
		If Not labelExpression Then Return currentLoop
		Local name:TNameExpressionSyntax = TNameExpressionSyntax(labelExpression)
		If Not name Or Not name.nameToken Then Return Null
		Local normalized:String = name.nameToken.text.ToLower()
		Local context:TCompilerLoopLoweringContext = currentLoop
		While context
			If context.sourceLabel = normalized Then Return context
			context = context.parent
		Wend
		Return Null
	End Method

	Function MarkLoopControl(context:TCompilerLoopLoweringContext, controlKind:Int)
		If Not context Then Return
		Local whileStatement:TCompilerIrWhile = TCompilerIrWhile(context.owner)
		If whileStatement Then
			If controlKind = IR_LOOP_CONTROL_EXIT Then whileStatement.hasExit = True Else whileStatement.hasContinue = True
			Return
		End If
		Local repeatStatement:TCompilerIrRepeat = TCompilerIrRepeat(context.owner)
		If repeatStatement Then
			If controlKind = IR_LOOP_CONTROL_EXIT Then repeatStatement.hasExit = True Else repeatStatement.hasContinue = True
			Return
		End If
		Local forStatement:TCompilerIrForRange = TCompilerIrForRange(context.owner)
		If forStatement Then
			If controlKind = IR_LOOP_CONTROL_EXIT Then forStatement.hasExit = True Else forStatement.hasContinue = True
			Return
		End If
		Local eachStatement:TCompilerIrForEachArray = TCompilerIrForEachArray(context.owner)
		If eachStatement Then
			If controlKind = IR_LOOP_CONTROL_EXIT Then eachStatement.hasExit = True Else eachStatement.hasContinue = True
			Return
		End If
		Local stringEachStatement:TCompilerIrForEachString = TCompilerIrForEachString(context.owner)
		If stringEachStatement Then
			If controlKind = IR_LOOP_CONTROL_EXIT Then stringEachStatement.hasExit = True Else stringEachStatement.hasContinue = True
			Return
		End If
		Local staticEachStatement:TCompilerIrForEachStaticArray = TCompilerIrForEachStaticArray(context.owner)
		If staticEachStatement Then
			If controlKind = IR_LOOP_CONTROL_EXIT Then staticEachStatement.hasExit = True Else staticEachStatement.hasContinue = True
			Return
		End If
		Local objectEachStatement:TCompilerIrForEachObject = TCompilerIrForEachObject(context.owner)
		If objectEachStatement Then
			If controlKind = IR_LOOP_CONTROL_EXIT Then objectEachStatement.hasExit = True Else objectEachStatement.hasContinue = True
		End If
	End Function

	Function IsCompilationDirective:Int(syntax:TSyntaxNode)
		Local raw:TRawStatementSyntax = TRawStatementSyntax(syntax)
		If Not raw Or Not raw.tokens.length Then Return False
		Select raw.tokens[0].text.ToLower()
			Case "module", "moduleinfo", "nodebug"
				Return True
		End Select
		Return False
	End Function

	Method LowerCompoundIndexAssignment:TCompilerIrStatement(assignment:TBoundAssignmentStatement, indexed:TBoundIndexExpression, bound:TBoundStatement)
		If Not assignment Or Not indexed Or Not assignment.indexAccess Or Not assignment.indexSetterAccess Then Return Null
		Local materializations:TCompilerIrMaterialize[] = New TCompilerIrMaterialize[1 + indexed.indexes.length]
		Local loweredReceiver:TCompilerIrExpression = LowerExpression(indexed.receiver)
		If Not loweredReceiver Then Return Null
		materializations[0] = BeginMaterialization(loweredReceiver, indexed.receiver.syntax)
		expressionOverrides.Insert(indexed.receiver, TemporaryReference(materializations[0], indexed.receiver, indexed.receiver.syntax, "index_receiver"))
		For Local index:Int = 0 Until indexed.indexes.length
			Local loweredIndex:TCompilerIrExpression = LowerExpression(indexed.indexes[index])
			If Not loweredIndex Then
				ClearCompoundIndexOverrides(indexed)
				Return Null
			End If
			materializations[index + 1] = BeginMaterialization(loweredIndex, indexed.indexes[index].syntax)
			expressionOverrides.Insert(indexed.indexes[index], TemporaryReference(materializations[index + 1], indexed.indexes[index], indexed.indexes[index].syntax, "index_argument"))
		Next

		Local updatedValue:TCompilerIrExpression
		If assignment.resolvedCall And assignment.resolvedCall.routine Then
			updatedValue = LowerResolvedOperatorCall(assignment.resolvedCall, indexed, [assignment.value], indexed)
		Else
			Local operation:TBoundBinaryExpression = New TBoundBinaryExpression
			operation.boundKind = BOUND_EXPRESSION_BINARY
			operation.syntax = indexed.syntax
			operation.semanticType = indexed.semanticType
			operation.operatorText = assignment.operatorText[1..]
			operation.left = indexed
			operation.right = assignment.value
			updatedValue = LowerExpression(operation)
		End If
		If Not updatedValue Then
			ClearCompoundIndexOverrides(indexed)
			Return Null
		End If

		' Feed the computed value into the selected []= overload without rebuilding
		' its source expression. The override retains the already-lowered compound
		' operation while the ordinary call path applies the setter's ABI and casts.
		Local valuePlaceholder:TBoundLiteralExpression = New TBoundLiteralExpression
		valuePlaceholder.boundKind = BOUND_EXPRESSION_LITERAL
		valuePlaceholder.syntax = assignment.value.syntax
		valuePlaceholder.semanticType = indexed.semanticType
		expressionOverrides.Insert(valuePlaceholder, updatedValue)
		Local setterCall:TBoundCallExpression = New TBoundCallExpression
		setterCall.boundKind = BOUND_EXPRESSION_CALL
		setterCall.syntax = indexed.syntax
		setterCall.semanticType = assignment.indexSetterAccess.resultType
		setterCall.isSynthetic = True
		setterCall.resolvedCall = assignment.indexSetterAccess.resolvedCall
		setterCall.receiver = indexed.receiver
		setterCall.arguments = indexed.indexes + [valuePlaceholder]
		Local setterExpression:TCompilerIrExpression = LowerExpression(setterCall)
		expressionOverrides.Remove(valuePlaceholder)
		ClearCompoundIndexOverrides(indexed)
		If Not setterExpression Then Return Null

		' Nest materializations in reverse so execution remains receiver, indexes,
		' getter/operation, setter, with every receiver and index evaluated once.
		Local sequenced:TCompilerIrExpression = setterExpression
		For Local index:Int = materializations.length - 1 To 0 Step -1
			materializations[index].expression = sequenced
			materializations[index].semanticType = setterExpression.semanticType
			sequenced = materializations[index]
		Next
		Local statement:TCompilerIrExpressionStatement = New TCompilerIrExpressionStatement
		statement.kind = IR_STATEMENT_EXPRESSION
		statement.source = SourceOf(bound.syntax)
		statement.expression = sequenced
		Return statement
	End Method

	Method ClearCompoundIndexOverrides(indexed:TBoundIndexExpression)
		If Not indexed Then Return
		expressionOverrides.Remove(indexed.receiver)
		For Local argument:TBoundExpression = EachIn indexed.indexes
			expressionOverrides.Remove(argument)
		Next
	End Method

	Method BuildInitializationPlan()
		Local plan:TCompilerIrInitializationPlan = New TCompilerIrInitializationPlan
		plan.unitKind = IR_UNIT_APPLICATION
		plan.unitName = "_bb_main"
		If analysis And analysis.model And analysis.model.moduleName.length And (Not options Or Not options.applicationBuild Or options.applicationSourceUnit) Then
			plan.unitKind = IR_UNIT_MODULE
			Local sourceUnitName:String
			If analysis.snapshot And analysis.snapshot.rootDocument Then
				sourceUnitName = StripExt(StripDir(analysis.snapshot.rootDocument.path))
			End If
			If options And options.sourceUnitPath.length Then sourceUnitName = StripExt(options.sourceUnitPath)
			plan.unitName = ModuleSourceUnitName(analysis.model.moduleName, SourceUnitIdentity(sourceUnitName))
		End If
		plan.registerFunctionName = plan.unitName + "_register"
		plan.initializeFunctionName = plan.unitName
		result.initializationPlan = plan
		If genericPlan Then
			For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
				If Not unit Or Not unit.specialization Or Not unit.ir Then Continue
				If options And options.coverageInstrumentation Then
					Local coverageRegistration:TCompilerIrGenericCoverageRegistration = New TCompilerIrGenericCoverageRegistration
					coverageRegistration.specializationIdentity = unit.specialization.identityDigest
					coverageRegistration.functionName = TCompilerGenericCUnitEmitter.GenericCoverageRegistrationName(unit.ir)
					If unit.ir.isRoutine And unit.ir.routine Then coverageRegistration.source = GenericIrSource(unit.ir.routine.source)
					plan.genericCoverageRegistrations :+ [coverageRegistration]
				End If
				If unit.ir.isRoutine And unit.ir.dynamicDispatchers.length Then
					Local registration:TCompilerIrGenericImplementationRegistration = New TCompilerIrGenericImplementationRegistration
					registration.specializationIdentity = unit.specialization.identityDigest
					registration.functionName = TCompilerGenericCUnitEmitter.DynamicImplementationRegistrationName(unit.ir)
					registration.source = GenericIrSource(unit.ir.routine.source)
					plan.genericImplementationRegistrations :+ [registration]
				End If
			Next
		End If

		If analysis And analysis.snapshot And analysis.snapshot.rootDocument Then
			Local seen:TMap = New TMap
			Local headerOwnershipSeen:TMap = New TMap
			' Include files are part of the same semantic/runtime unit. Their
			' module imports therefore contribute dependency initialization and
			' authoritative headers just as imports written in the root do.
			For Local document:TSourceDocumentModel = EachIn analysis.snapshot.documents
				If Not document Then Continue
				For Local edge:TImportEdge = EachIn document.imports
					If Not edge Or Not edge.target Then Continue
					Local writtenLogicalName:String = edge.target.logicalName
					' An interface dependency can be interned first through a
					' transitive import with different relative spelling.  Publication
					' must retain the spelling at this source edge, not whichever route
					' happened to load the shared dependency first.
					If edge.syntax And edge.syntax.targetText.length Then writtenLogicalName = edge.syntax.targetText
					Local logicalName:String = writtenLogicalName.ToLower()
					Local sourceUnitPath:String
					Local dependencyIdentity:String = logicalName
					If logicalName.EndsWith(".bmx") Then
						sourceUnitPath = ResolveQuotedSourceUnitPath(writtenLogicalName, edge.target)
						If Not sourceUnitPath.length Then
							AddUnsupported("BMXC1110", TBccMessages.IrLoweringQuotedSourcePathEscapesRoot(), edge.syntax)
							Continue
						End If
						dependencyIdentity = sourceUnitPath
					End If
					If seen.Contains(dependencyIdentity) Then Continue
					seen.Insert(dependencyIdentity, dependencyIdentity)
					Local dependency:TCompilerIrDependency = New TCompilerIrDependency
					dependency.logicalName = logicalName
					dependency.interfacePath = edge.target.path
					If logicalName.EndsWith(".bmx") Then
						dependency.logicalName = writtenLogicalName
						dependency.sourceUnitPath = sourceUnitPath
						Local sourceDirectory:String = ExtractDir(sourceUnitPath)
						If sourceDirectory.length Then sourceDirectory :+ "/"
						dependency.headerPath = sourceDirectory + ".bmx/" + StripExt(StripDir(edge.target.path)) + ".h"
						' Public module headers may themselves be included from any
						' downstream module directory. Qualify an owned secondary
						' header from the SDK module include root in that case.
						If analysis.model.moduleName.length And (Not options Or Not options.applicationBuild) Then
							dependency.headerPath = analysis.model.moduleName.ToLower().Replace(".", ".mod/") + ".mod/" + dependency.headerPath
						End If
						Local sourceOwnerIdentity:String = analysis.model.moduleName
						If options And options.applicationBuild And options.applicationIdentity.length Then sourceOwnerIdentity = options.applicationIdentity
						dependency.initializeFunctionName = ModuleSourceUnitName(sourceOwnerIdentity, SourceUnitIdentity(StripExt(sourceUnitPath)))
					Else
						dependency.headerPath = ModuleHeaderPath(logicalName)
						dependency.initializeFunctionName = ModuleUnitName(logicalName)
					End If
					dependency.registerFunctionName = dependency.initializeFunctionName + "_register"
					dependency.source = SourceOf(edge.syntax)
					plan.dependencies :+ [dependency]
					plan.registrationSteps :+ [InitializationStep(IR_INIT_REGISTER_DEPENDENCY, dependency, dependency.source)]
					RegisterHeaderOwnership(edge.target, headerOwnershipSeen)
				Next
			Next
		End If

		plan.initializationSteps :+ [InitializationStep(IR_INIT_INITIALIZE_STRINGS, Null, result.functions[0].source)]
		If HasGlobalStorage() Then plan.initializationSteps :+ [InitializationStep(IR_INIT_ADD_GC_ROOTS, Null, result.functions[0].source)]
		For Local dependency:TCompilerIrDependency = EachIn plan.dependencies
			plan.initializationSteps :+ [InitializationStep(IR_INIT_INITIALIZE_DEPENDENCY, dependency, dependency.source)]
		Next
		If plan.unitKind = IR_UNIT_APPLICATION Then plan.initializationSteps :+ [InitializationStep(IR_INIT_RUN_ATSTART, Null, result.functions[0].source)]
		plan.initializationSteps :+ [InitializationStep(IR_INIT_EXECUTE_GLOBAL_BODY, Null, result.functions[0].source)]
	End Method

	Method RegisterHeaderOwnership(dependency:TInterfaceDependency, seen:TMap)
		If Not dependency Or Not dependency.logicalName.length Then Return
		Local logicalName:String = dependency.logicalName.ToLower()
		' Quoted companion-source headers form part of the including module's
		' public header chain. They are not module owners themselves, but their
		' imports still contribute authoritative declarations downstream.
		Local traversalKey:String = "dependency:" + dependency.path.ToLower()
		If Not dependency.path.length Then traversalKey = "dependency:" + logicalName
		If seen.Contains(traversalKey) Then Return
		seen.Insert(traversalKey, traversalKey)
		If logicalName.Find("/") < 0 And Not logicalName.EndsWith(".bmx") Then
			Local moduleKey:String = "module:" + logicalName
			If Not seen.Contains(moduleKey) Then
				seen.Insert(moduleKey, moduleKey)
				result.headerOwnedModules :+ [logicalName]
			End If
		End If
		For Local imported:TInterfaceDependency = EachIn dependency.imports
			RegisterHeaderOwnership(imported, seen)
		Next
	End Method

	Method ModuleHeaderPath:String(moduleName:String)
		Local normalized:String = moduleName.ToLower()
		Local dot:Int = normalized.FindLast(".")
		If dot < 0 Then Return ""
		Local leaf:String = normalized[dot + 1..]
		Local mung:String
		If options Then mung = options.InterfaceMung()
		Return normalized.Replace(".", ".mod/") + ".mod/.bmx/" + leaf + ".bmx." + mung + ".h"
	End Method

	Method RegisterSymbol:String(symbol:TSymbol, prefix:String)
		If Not symbol Then Return ""
		Local existing:String = String(symbolsById.ValueForKey(symbol))
		If existing.length Then Return existing
		Local identifier:String
		If prefix = "g" Then
			' Local/parameter numbering restarts for readable per-routine IR,
			' but Globals can be referenced from any routine and therefore need
			' module-wide identity. This includes function-scope Globals.
			identifier = prefix + nextGlobalSymbolId
			nextGlobalSymbolId :+ 1
		Else
			identifier = prefix + nextSymbolId
		End If
		nextSymbolId :+ 1
		symbolsById.Insert(symbol, identifier)
		Return identifier
	End Method
End Type
