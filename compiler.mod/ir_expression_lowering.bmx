' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "ir_layout_lowering.bmx"

Type TCompilerIrExpressionLowerer Extends TCompilerIrLayoutLowerer Abstract
	Method ActiveSuperDispatchClass:TCompilerIrClass()
		If currentClass Then Return currentClass
		Local selfPlan:TCompilerClosureCapturePlan = CaptureSelfPlan(currentIncomingClosureCapturePlan)
		If selfPlan And selfPlan.selfType Then
			Return ClassForType(selfPlan.selfType)
		End If
		Return Null
	End Method

	Method TryLowerSequenceTerminal:TCompilerIrExpression(call:TBoundCallExpression, bound:TBoundExpression)
		Local plan:TCompilerSequenceFusionPlan = RecognizeSequenceFusion(call)
		If Not plan Then Return Null

		Local inputs:TBoundExpression[] = [plan.source]
		For Local stage:TCompilerSequenceFusionStage = EachIn plan.stages
			inputs :+ [stage.argument]
		Next
		inputs :+ plan.terminalArguments

		Local helper:TCompilerIrFunction = BuildSequenceFusionHelper(plan, bound)
		If Not helper Then Return Null
		result.functions :+ [helper]

		Local loweredInputs:TCompilerIrExpression[] = New TCompilerIrExpression[inputs.length]
		Local materializations:TCompilerIrMaterialize[] = New TCompilerIrMaterialize[inputs.length]
		Local arguments:TCompilerIrExpression[] = New TCompilerIrExpression[inputs.length]
		For Local index:Int = 0 Until inputs.length
			loweredInputs[index] = LowerExpression(inputs[index])
			If Not loweredInputs[index] Then Return Null
			materializations[index] = BeginMaterialization(loweredInputs[index], inputs[index].syntax)
			Local callable:TCallableSemanticType = TCallableSemanticType(inputs[index].semanticType)
			If callable Then
				materializations[index].temporaryCallableReturnType = TypeName(callable.returnType)
				materializations[index].temporaryCallableParameters = CallableParameters(callable)
				materializations[index].temporaryCallableCallingConvention = callable.callingConvention
			End If
			arguments[index] = TemporaryReference(materializations[index], inputs[index], inputs[index].syntax, "sequence")
		Next

		Local fusedCall:TCompilerIrCall = New TCompilerIrCall
		InitializeExpression(fusedCall, IR_EXPRESSION_CALL, bound)
		fusedCall.functionId = helper.functionId
		fusedCall.functionName = helper.name
		fusedCall.dispatchKind = IR_CALL_DISPATCH_DIRECT
		fusedCall.arguments = arguments
		Local fused:TCompilerIrExpression = fusedCall
		For Local index:Int = materializations.length - 1 To 0 Step -1
			materializations[index].expression = fused
			materializations[index].semanticType = fusedCall.semanticType
			fused = materializations[index]
		Next
		Return fused
	End Method

	Method RecognizeSequenceFusion:TCompilerSequenceFusionPlan(call:TBoundCallExpression)
		If Not call Or Not call.resolvedCall Or Not call.resolvedCall.routine Or Not IsSequenceRoutine(call.resolvedCall.routine) Then Return Null
		Local plan:TCompilerSequenceFusionPlan = New TCompilerSequenceFusionPlan
		Select call.resolvedCall.routine.name.ToLower()
			Case "fold"
				If call.arguments.length <> 2 Then Return Null
				plan.terminalKind = SEQUENCE_FUSION_FOLD
			Case "count"
				If call.arguments.length > 1 Then Return Null
				plan.terminalKind = SEQUENCE_FUSION_COUNT
			Case "any"
				If call.arguments.length > 1 Then Return Null
				plan.terminalKind = SEQUENCE_FUSION_ANY
			Case "all"
				If call.arguments.length <> 1 Then Return Null
				plan.terminalKind = SEQUENCE_FUSION_ALL
			Case "firstornone"
				If call.arguments.length > 1 Then Return Null
				plan.terminalKind = SEQUENCE_FUSION_FIRST_OR_NONE
			Case "lastornone"
				If call.arguments.length Then Return Null
				plan.terminalKind = SEQUENCE_FUSION_LAST_OR_NONE
			Case "foreach"
				If call.arguments.length <> 1 Then Return Null
				plan.terminalKind = SEQUENCE_FUSION_FOR_EACH
			Case "toarray"
				If call.arguments.length Then Return Null
				plan.terminalKind = SEQUENCE_FUSION_TO_ARRAY
			Default
				Return Null
		End Select
		If Not call.receiver Or Not RecognizeSequenceSource(call.receiver, plan) Then Return Null
		plan.terminalArguments = call.arguments
		plan.resultType = call.semanticType
		If Not IsVoidType(plan.resultType) And Not IsSupportedValueType(plan.resultType) Then Return Null
		Local elementType:TSemanticType = SequenceElementType(call.receiver.semanticType)
		If Not elementType Then Return Null
		Select plan.terminalKind
			Case SEQUENCE_FUSION_FOLD
				If TypeName(call.arguments[0].semanticType).ToLower() <> TypeName(plan.resultType).ToLower() Or Not IsFoldSequenceClosure(call.arguments[1], plan.resultType, elementType) Then Return Null
			Case SEQUENCE_FUSION_COUNT
				If call.arguments.length And Not IsUnarySequenceClosure(call.arguments[0], elementType, "Int") Then Return Null
			Case SEQUENCE_FUSION_ANY
				If call.arguments.length And Not IsUnarySequenceClosure(call.arguments[0], elementType, "Int") Then Return Null
			Case SEQUENCE_FUSION_ALL
				If Not IsUnarySequenceClosure(call.arguments[0], elementType, "Int") Then Return Null
			Case SEQUENCE_FUSION_FIRST_OR_NONE, SEQUENCE_FUSION_LAST_OR_NONE
				Local optionalType:TNamedSemanticType = TNamedSemanticType(plan.resultType)
				If Not optionalType Or Not optionalType.symbol Or optionalType.symbol.originModule.ToLower() <> "brl.optional" Or optionalType.symbol.name.ToLower() <> "optional" Or optionalType.typeArguments.length <> 1 Then Return Null
				If TypeName(optionalType.typeArguments[0]).ToLower() <> TypeName(elementType).ToLower() Then Return Null
				If plan.terminalKind = SEQUENCE_FUSION_FIRST_OR_NONE And call.arguments.length And Not IsUnarySequenceClosure(call.arguments[0], elementType, "Int") Then Return Null
			Case SEQUENCE_FUSION_FOR_EACH
				If Not IsUnarySequenceClosure(call.arguments[0], elementType, "Void") Then Return Null
			Case SEQUENCE_FUSION_TO_ARRAY
				Local resultArray:TArraySemanticType = TArraySemanticType(plan.resultType)
				If Not resultArray Or resultArray.rank <> 1 Or TypeName(resultArray.elementType).ToLower() <> TypeName(elementType).ToLower() Then Return Null
		End Select
		Return plan
	End Method

	Method RecognizeSequenceSource:Int(expression:TBoundExpression, plan:TCompilerSequenceFusionPlan)
		Local call:TBoundCallExpression = TBoundCallExpression(expression)
		If Not call Or Not call.resolvedCall Or Not call.resolvedCall.routine Or Not IsSequenceRoutine(call.resolvedCall.routine) Then Return False
		Local name:String = call.resolvedCall.routine.name.ToLower()
		If name = "fromarray" Then
			If call.arguments.length <> 1 Or call.receiver Or Not SequenceElementType(call.staticReceiverType) Then Return False
			Local arrayType:TArraySemanticType = TArraySemanticType(call.arguments[0].semanticType)
			If Not arrayType Or arrayType.rank <> 1 Or Not IsSupportedArrayElementType(arrayType.elementType) Then Return False
			plan.source = call.arguments[0]
			plan.sourceElementType = arrayType.elementType
			Return True
		End If
		If Not call.receiver Or call.arguments.length <> 1 Or Not RecognizeSequenceSource(call.receiver, plan) Then Return False
		Local stage:TCompilerSequenceFusionStage = New TCompilerSequenceFusionStage
		stage.argument = call.arguments[0]
		stage.inputType = SequenceElementType(call.receiver.semanticType)
		stage.outputType = SequenceElementType(call.semanticType)
		If Not stage.inputType Or Not stage.outputType Then Return False
		Select name
			Case "filter"
				stage.kind = SEQUENCE_FUSION_FILTER
				If Not IsUnarySequenceClosure(stage.argument, stage.inputType, "Int") Then Return False
			Case "map"
				stage.kind = SEQUENCE_FUSION_MAP
				If Not IsUnarySequenceClosure(stage.argument, stage.inputType, TypeName(stage.outputType)) Then Return False
			Case "take"
				stage.kind = SEQUENCE_FUSION_TAKE
				If TypeName(stage.argument.semanticType).ToLower() <> "int" Then Return False
			Case "skip"
				stage.kind = SEQUENCE_FUSION_SKIP
				If TypeName(stage.argument.semanticType).ToLower() <> "int" Then Return False
			Case "takewhile"
				stage.kind = SEQUENCE_FUSION_TAKE_WHILE
				If Not IsUnarySequenceClosure(stage.argument, stage.inputType, "Int") Then Return False
			Case "skipwhile"
				stage.kind = SEQUENCE_FUSION_SKIP_WHILE
				If Not IsUnarySequenceClosure(stage.argument, stage.inputType, "Int") Then Return False
			Default
				Return False
		End Select
		plan.stages :+ [stage]
		Return True
	End Method

	Function IsSequenceRoutine:Int(routine:TSymbol)
		If Not routine Or routine.kind <> SYMBOL_ROUTINE Or routine.originModule.ToLower() <> "brl.sequence" Then Return False
		If Not routine.containingScope Or Not routine.containingScope.owner Then Return False
		Local owner:TSymbol = routine.containingScope.owner
		Return owner.name.ToLower() = "sequence" And owner.genericArity = 1
	End Function

	Function SequenceElementType:TSemanticType(value:TSemanticType)
		Local named:TNamedSemanticType = TNamedSemanticType(value)
		If named And named.symbol And named.symbol.name.ToLower() = "sequence" And named.symbol.originModule.ToLower() = "brl.sequence" And named.typeArguments.length = 1 Then Return named.typeArguments[0]
		Return Null
	End Function

	Method IsUnarySequenceClosure:Int(argument:TBoundExpression, inputType:TSemanticType, outputType:String)
		If Not argument Then Return False
		Local closure:TClosureSemanticType = TClosureSemanticType(argument.semanticType)
		Local callable:TCallableSemanticType = TCallableSemanticType(argument.semanticType)
		If closure Then callable = closure.signature
		If Not callable Or callable.parameterTypes.length <> 1 Then Return False
		If callable.parameterModes.length And callable.parameterModes[0] <> PARAMETER_PASS_VALUE Then Return False
		Return TypeName(callable.parameterTypes[0]).ToLower() = TypeName(inputType).ToLower() And TypeName(callable.returnType).ToLower() = outputType.ToLower()
	End Method

	Method IsFoldSequenceClosure:Int(argument:TBoundExpression, resultType:TSemanticType, elementType:TSemanticType)
		If Not argument Then Return False
		Local closure:TClosureSemanticType = TClosureSemanticType(argument.semanticType)
		Local callable:TCallableSemanticType = TCallableSemanticType(argument.semanticType)
		If closure Then callable = closure.signature
		If Not callable Or callable.parameterTypes.length <> 2 Then Return False
		For Local mode:Int = EachIn callable.parameterModes
			If mode <> PARAMETER_PASS_VALUE Then Return False
		Next
		Return TypeName(callable.parameterTypes[0]).ToLower() = TypeName(resultType).ToLower() And ..
			TypeName(callable.parameterTypes[1]).ToLower() = TypeName(elementType).ToLower() And ..
			TypeName(callable.returnType).ToLower() = TypeName(resultType).ToLower()
	End Method

	Method BuildSequenceFusionHelper:TCompilerIrFunction(plan:TCompilerSequenceFusionPlan, bound:TBoundExpression)
		Local optionalFactory:TCompilerIrImportedStructRoutine
		If plan.terminalKind = SEQUENCE_FUSION_FIRST_OR_NONE Or plan.terminalKind = SEQUENCE_FUSION_LAST_OR_NONE Then
			optionalFactory = FusionImportedStructTypeFunction(plan.resultType, "FromValue", TypeName(FusionFinalElementType(plan)))
			If Not optionalFactory Then Return Null
		End If
		Local helper:TCompilerIrFunction = New TCompilerIrFunction
		helper.functionId = "fn" + nextFunctionId
		nextFunctionId :+ 1
		helper.name = "$sequence_fused_" + helper.functionId
		helper.debugName = helper.name
		helper.returnType = TypeName(plan.resultType)
		helper.source = SourceOf(bound.syntax)
		helper.suppressDebugInfo = True
		helper.body = New TCompilerIrBlock
		helper.body.source = helper.source

		Local sourceParameter:TCompilerIrParameter = FusionParameter(plan.source, helper.functionId + "_source", "source")
		helper.parameters = [sourceParameter]
		Local parameterIndex:Int = 1
		For Local stage:TCompilerSequenceFusionStage = EachIn plan.stages
			stage.parameter = FusionParameter(stage.argument, helper.functionId + "_p" + parameterIndex, "operator" + parameterIndex)
			helper.parameters :+ [stage.parameter]
			parameterIndex :+ 1
		Next
		plan.terminalParameters = New TCompilerIrParameter[plan.terminalArguments.length]
		For Local index:Int = 0 Until plan.terminalArguments.length
			Local parameter:TCompilerIrParameter = FusionParameter(plan.terminalArguments[index], helper.functionId + "_p" + parameterIndex, "terminal" + index)
			plan.terminalParameters[index] = parameter
			helper.parameters :+ [parameter]
			parameterIndex :+ 1
		Next

		Local accumulator:TCompilerIrSymbolReference
		If plan.terminalKind = SEQUENCE_FUSION_FOLD Or plan.terminalKind = SEQUENCE_FUSION_COUNT Or plan.terminalKind = SEQUENCE_FUSION_TO_ARRAY Or plan.terminalKind = SEQUENCE_FUSION_LAST_OR_NONE Then
			Local accumulatorType:String = helper.returnType
			If plan.terminalKind = SEQUENCE_FUSION_TO_ARRAY Then accumulatorType = "Int"
			accumulator = FusionSymbol(helper.functionId + "_result", "result", accumulatorType, helper.source)
			Local initial:TCompilerIrExpression = ScalarDefault("Int", helper.source)
			If plan.terminalKind = SEQUENCE_FUSION_FOLD Then initial = FusionSymbolForParameter(plan.terminalParameters[0], helper.source)
			If plan.terminalKind = SEQUENCE_FUSION_LAST_OR_NONE Then initial = StructDefault(plan.resultType, helper.source, plan.source.syntax)
			helper.body.statements :+ [FusionVariable(accumulator, initial, helper.source)]
		End If

		For Local stage:TCompilerSequenceFusionStage = EachIn plan.stages
			If stage.kind = SEQUENCE_FUSION_TAKE Or stage.kind = SEQUENCE_FUSION_SKIP Then
				stage.counterSymbolId = helper.functionId + "_counter" + helper.body.statements.length
				Local counter:TCompilerIrSymbolReference = FusionSymbol(stage.counterSymbolId, "remaining", "Int", helper.source)
				helper.body.statements :+ [FusionVariable(counter, FusionSymbolForParameter(stage.parameter, helper.source), helper.source)]
			Else If stage.kind = SEQUENCE_FUSION_SKIP_WHILE Then
				stage.stateSymbolId = helper.functionId + "_state" + helper.body.statements.length
				Local state:TCompilerIrSymbolReference = FusionState(stage, helper.source)
				helper.body.statements :+ [FusionVariable(state, FusionIntLiteral(1, helper.source), helper.source)]
			End If
		Next

		Local outputArray:TCompilerIrSymbolReference
		Local outputCapacity:TCompilerIrSymbolReference
		If plan.terminalKind = SEQUENCE_FUSION_TO_ARRAY Then
			Local arrayType:TArraySemanticType = TArraySemanticType(plan.resultType)
			If Not arrayType Then Return Null
			outputCapacity = FusionSymbol(helper.functionId + "_capacity", "capacity", "Int", helper.source)
			Local sourceLength:TCompilerIrExpression = FusionArrayLength(FusionSymbolForParameter(sourceParameter, helper.source), helper.source)
			helper.body.statements :+ [FusionVariable(outputCapacity, sourceLength, helper.source)]
			For Local stage:TCompilerSequenceFusionStage = EachIn plan.stages
				If stage.kind <> SEQUENCE_FUSION_TAKE Then Continue
				Local takeCounter:TCompilerIrSymbolReference = FusionCounter(stage, helper.source)
				Local nonPositive:TCompilerIrExpression = FusionBinary("<=", takeCounter, FusionIntLiteral(0, helper.source), helper.source)
				Local tighter:TCompilerIrExpression = FusionBinary("<", takeCounter, outputCapacity, helper.source)
				Local useTake:TCompilerIrStatement = FusionAssignment(outputCapacity, "=", takeCounter, helper.source)
				Local clamp:TCompilerIrStatement = FusionIf(nonPositive, [FusionAssignment(outputCapacity, "=", FusionIntLiteral(0, helper.source), helper.source)], [FusionIf(tighter, [useTake], Null, helper.source)], helper.source)
				helper.body.statements :+ [clamp]
			Next
			outputArray = FusionSymbol(helper.functionId + "_values", "values", helper.returnType, helper.source)
			Local allocation:TCompilerIrArrayNew = FusionArrayNew(arrayType, outputCapacity, helper.source)
			If Not allocation Then Return Null
			helper.body.statements :+ [FusionVariable(outputArray, allocation, helper.source)]
		End If

		Local terminalDefault:TCompilerIrExpression = FusionTerminalDefault(plan, accumulator, outputArray, helper.source)
		For Local stage:TCompilerSequenceFusionStage = EachIn plan.stages
			If stage.kind <> SEQUENCE_FUSION_TAKE Then Continue
			Local exhausted:TCompilerIrExpression = FusionBinary("<=", FusionCounter(stage, helper.source), ScalarDefault("Int", helper.source), helper.source)
			Local emptyResult:TCompilerIrExpression = terminalDefault
			If plan.terminalKind = SEQUENCE_FUSION_TO_ARRAY Then emptyResult = outputArray
			helper.body.statements :+ [FusionIf(exhausted, [FusionReturn(emptyResult, helper.source)], Null, helper.source)]
		Next

		Local loop:TCompilerIrForEachArray = New TCompilerIrForEachArray
		loop.kind = IR_STATEMENT_FOR_EACH_ARRAY
		loop.source = helper.source
		loop.loopId = "sequence_" + helper.functionId
		loop.variableType = TypeName(plan.sourceElementType)
		loop.elementType = loop.variableType
		loop.declaresVariable = True
		loop.variableSymbolId = helper.functionId + "_value0"
		loop.variableName = "value"
		loop.target = FusionSymbol(loop.variableSymbolId, loop.variableName, loop.variableType, helper.source)
		loop.collection = FusionSymbolForParameter(sourceParameter, helper.source)
		loop.collectionTemporaryId = helper.functionId + "_array"
		loop.indexTemporaryId = helper.functionId + "_index"
		loop.elementTemporaryId = helper.functionId + "_element"
		loop.elementValue = FusionSymbol(loop.elementTemporaryId, "element", loop.elementType, helper.source)
		loop.body = New TCompilerIrBlock
		loop.body.source = helper.source

		Local value:TCompilerIrExpression = loop.target
		Local activeTakes:TCompilerIrSymbolReference[] = New TCompilerIrSymbolReference[0]
		Local mapIndex:Int
		For Local stage:TCompilerSequenceFusionStage = EachIn plan.stages
			Select stage.kind
				Case SEQUENCE_FUSION_FILTER
					Local predicate:TCompilerIrExpression = FusionCallableCall(stage.argument, stage.parameter, [value], helper.source)
					Local rejected:TCompilerIrUnary = FusionNot(predicate, helper.source)
					loop.body.statements :+ [FusionIf(rejected, FusionStopOrContinue(activeTakes, loop, helper.source), Null, helper.source)]
				Case SEQUENCE_FUSION_MAP
					Local mapped:TCompilerIrExpression = FusionCallableCall(stage.argument, stage.parameter, [value], helper.source)
					Local mappedSymbol:TCompilerIrSymbolReference = FusionSymbol(helper.functionId + "_mapped" + mapIndex, "mapped" + mapIndex, TypeName(stage.outputType), helper.source)
					mapIndex :+ 1
					loop.body.statements :+ [FusionVariable(mappedSymbol, mapped, helper.source)]
					value = mappedSymbol
				Case SEQUENCE_FUSION_TAKE
					Local takeCounter:TCompilerIrSymbolReference = FusionCounter(stage, helper.source)
					Local takeExhausted:TCompilerIrExpression = FusionBinary("<=", takeCounter, ScalarDefault("Int", helper.source), helper.source)
					loop.body.statements :+ [FusionIf(takeExhausted, [FusionLoopControl(IR_LOOP_CONTROL_EXIT, loop.loopId, helper.source)], Null, helper.source)]
					loop.hasExit = True
					loop.body.statements :+ [FusionAssignment(takeCounter, ":-", FusionIntLiteral(1, helper.source), helper.source)]
					activeTakes :+ [takeCounter]
				Case SEQUENCE_FUSION_SKIP
					Local skipCounter:TCompilerIrSymbolReference = FusionCounter(stage, helper.source)
					Local skipping:TCompilerIrExpression = FusionBinary(">", skipCounter, ScalarDefault("Int", helper.source), helper.source)
					Local skipBody:TCompilerIrStatement[] = [FusionAssignment(skipCounter, ":-", FusionIntLiteral(1, helper.source), helper.source)] + FusionStopOrContinue(activeTakes, loop, helper.source)
					loop.body.statements :+ [FusionIf(skipping, skipBody, Null, helper.source)]
				Case SEQUENCE_FUSION_TAKE_WHILE
					Local takeWhilePredicate:TCompilerIrExpression = FusionCallableCall(stage.argument, stage.parameter, [value], helper.source)
					Local takeWhileRejected:TCompilerIrUnary = FusionNot(takeWhilePredicate, helper.source)
					loop.body.statements :+ [FusionIf(takeWhileRejected, [FusionLoopControl(IR_LOOP_CONTROL_EXIT, loop.loopId, helper.source)], Null, helper.source)]
					loop.hasExit = True
				Case SEQUENCE_FUSION_SKIP_WHILE
					Local skipWhileState:TCompilerIrSymbolReference = FusionState(stage, helper.source)
					Local skipWhilePredicate:TCompilerIrExpression = FusionCallableCall(stage.argument, stage.parameter, [value], helper.source)
					Local keepSkipping:TCompilerIrStatement[] = FusionStopOrContinue(activeTakes, loop, helper.source)
					Local stopSkipping:TCompilerIrStatement = FusionAssignment(skipWhileState, "=", FusionIntLiteral(0, helper.source), helper.source)
					Local testPrefix:TCompilerIrStatement = FusionIf(skipWhilePredicate, keepSkipping, [stopSkipping], helper.source)
					loop.body.statements :+ [FusionIf(skipWhileState, [testPrefix], Null, helper.source)]
			End Select
		Next

		Select plan.terminalKind
			Case SEQUENCE_FUSION_FOLD
				Local folded:TCompilerIrExpression = FusionCallableCall(plan.terminalArguments[1], plan.terminalParameters[1], [accumulator, value], helper.source)
				loop.body.statements :+ [FusionAssignment(accumulator, "=", folded, helper.source)]
			Case SEQUENCE_FUSION_COUNT
				Local increment:TCompilerIrStatement = FusionAssignment(accumulator, ":+", FusionIntLiteral(1, helper.source), helper.source)
				If plan.terminalArguments.length Then
					Local countMatch:TCompilerIrExpression = FusionCallableCall(plan.terminalArguments[0], plan.terminalParameters[0], [value], helper.source)
					loop.body.statements :+ [FusionIf(countMatch, [increment], Null, helper.source)]
				Else
					loop.body.statements :+ [increment]
				End If
			Case SEQUENCE_FUSION_ANY
				If plan.terminalArguments.length Then
					Local anyMatch:TCompilerIrExpression = FusionCallableCall(plan.terminalArguments[0], plan.terminalParameters[0], [value], helper.source)
					loop.body.statements :+ [FusionIf(anyMatch, [FusionReturn(FusionIntLiteral(1, helper.source), helper.source)], Null, helper.source)]
				Else
					loop.body.statements :+ [FusionReturn(FusionIntLiteral(1, helper.source), helper.source)]
				End If
			Case SEQUENCE_FUSION_ALL
				Local allMatch:TCompilerIrExpression = FusionCallableCall(plan.terminalArguments[0], plan.terminalParameters[0], [value], helper.source)
				loop.body.statements :+ [FusionIf(FusionNot(allMatch, helper.source), [FusionReturn(ScalarDefault("Int", helper.source), helper.source)], Null, helper.source)]
			Case SEQUENCE_FUSION_FIRST_OR_NONE
				Local firstResult:TCompilerIrStatement = FusionReturn(FusionImportedStructTypeFunctionCall(optionalFactory, plan.resultType, [value], helper.source), helper.source)
				If plan.terminalArguments.length Then
					Local firstMatch:TCompilerIrExpression = FusionCallableCall(plan.terminalArguments[0], plan.terminalParameters[0], [value], helper.source)
					loop.body.statements :+ [FusionIf(firstMatch, [firstResult], Null, helper.source)]
				Else
					loop.body.statements :+ [firstResult]
				End If
			Case SEQUENCE_FUSION_LAST_OR_NONE
				Local lastValue:TCompilerIrExpression = FusionImportedStructTypeFunctionCall(optionalFactory, plan.resultType, [value], helper.source)
				loop.body.statements :+ [FusionAssignment(accumulator, "=", lastValue, helper.source)]
			Case SEQUENCE_FUSION_FOR_EACH
				Local invoked:TCompilerIrExpression = FusionCallableCall(plan.terminalArguments[0], plan.terminalParameters[0], [value], helper.source)
				loop.body.statements :+ [FusionExpressionStatement(invoked, helper.source)]
			Case SEQUENCE_FUSION_TO_ARRAY
				Local outputElement:TCompilerIrArrayElement = FusionArrayElement(outputArray, accumulator, TArraySemanticType(plan.resultType), helper.source)
				If Not outputElement Then Return Null
				loop.body.statements :+ [FusionAssignment(outputElement, "=", value, helper.source)]
				loop.body.statements :+ [FusionAssignment(accumulator, ":+", FusionIntLiteral(1, helper.source), helper.source)]
		End Select

		If activeTakes.length Then
			Local finalExhausted:TCompilerIrExpression = FusionAnyTakeExhausted(activeTakes, helper.source)
			loop.body.statements :+ [FusionIf(finalExhausted, [FusionLoopControl(IR_LOOP_CONTROL_EXIT, loop.loopId, helper.source)], Null, helper.source)]
			loop.hasExit = True
		End If
		helper.body.statements :+ [loop]
		If plan.terminalKind = SEQUENCE_FUSION_TO_ARRAY Then
			Local exact:TCompilerIrExpression = FusionBinary("=", accumulator, outputCapacity, helper.source)
			helper.body.statements :+ [FusionIf(exact, [FusionReturn(outputArray, helper.source)], Null, helper.source)]
		End If
		helper.body.statements :+ [FusionReturn(FusionTerminalDefault(plan, accumulator, outputArray, helper.source), helper.source)]
		Return helper
	End Method

	Method FusionParameter:TCompilerIrParameter(bound:TBoundExpression, symbolId:String, name:String)
		Local parameter:TCompilerIrParameter = New TCompilerIrParameter
		parameter.symbolId = symbolId
		parameter.name = name
		parameter.semanticType = TypeName(bound.semanticType)
		PopulateParameterShape(parameter, bound.semanticType)
		Return parameter
	End Method

	Function FusionSymbolForParameter:TCompilerIrSymbolReference(parameter:TCompilerIrParameter, source:TCompilerSourceLocation)
		Return FusionSymbol(parameter.symbolId, parameter.name, parameter.semanticType, source)
	End Function

	Function FusionSymbol:TCompilerIrSymbolReference(symbolId:String, name:String, semanticType:String, source:TCompilerSourceLocation)
		Local symbol:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
		symbol.kind = IR_EXPRESSION_SYMBOL
		symbol.symbolId = symbolId
		symbol.name = name
		symbol.semanticType = semanticType
		symbol.source = source
		Return symbol
	End Function

	Function FusionVariable:TCompilerIrVariableDeclaration(symbol:TCompilerIrSymbolReference, initializer:TCompilerIrExpression, source:TCompilerSourceLocation)
		Local variable:TCompilerIrVariableDeclaration = New TCompilerIrVariableDeclaration
		variable.kind = IR_STATEMENT_VARIABLE
		variable.symbolId = symbol.symbolId
		variable.name = symbol.name
		variable.semanticType = symbol.semanticType
		variable.storage = "local"
		variable.hasExplicitInitializer = True
		variable.initializer = initializer
		variable.source = source
		Return variable
	End Function

	Function FusionAssignment:TCompilerIrAssignment(target:TCompilerIrExpression, operatorText:String, value:TCompilerIrExpression, source:TCompilerSourceLocation)
		Local assignment:TCompilerIrAssignment = New TCompilerIrAssignment
		assignment.kind = IR_STATEMENT_ASSIGNMENT
		assignment.target = target
		assignment.operatorText = operatorText
		assignment.value = value
		assignment.source = source
		Return assignment
	End Function

	Function FusionIf:TCompilerIrIf(condition:TCompilerIrExpression, thenStatements:TCompilerIrStatement[], elseStatements:TCompilerIrStatement[], source:TCompilerSourceLocation)
		Local conditional:TCompilerIrIf = New TCompilerIrIf
		conditional.kind = IR_STATEMENT_IF
		conditional.condition = condition
		conditional.source = source
		conditional.thenBody = New TCompilerIrBlock
		conditional.thenBody.source = source
		conditional.thenBody.statements = thenStatements
		If elseStatements Then
			conditional.elseBody = New TCompilerIrBlock
			conditional.elseBody.source = source
			conditional.elseBody.statements = elseStatements
		End If
		Return conditional
	End Function

	Function FusionReturn:TCompilerIrReturn(value:TCompilerIrExpression, source:TCompilerSourceLocation)
		Local returned:TCompilerIrReturn = New TCompilerIrReturn
		returned.kind = IR_STATEMENT_RETURN
		returned.expression = value
		returned.source = source
		Return returned
	End Function

	Function FusionExpressionStatement:TCompilerIrExpressionStatement(expression:TCompilerIrExpression, source:TCompilerSourceLocation)
		Local statement:TCompilerIrExpressionStatement = New TCompilerIrExpressionStatement
		statement.kind = IR_STATEMENT_EXPRESSION
		statement.expression = expression
		statement.source = source
		Return statement
	End Function

	Function FusionLoopControl:TCompilerIrLoopControl(kind:Int, loopId:String, source:TCompilerSourceLocation)
		Local control:TCompilerIrLoopControl = New TCompilerIrLoopControl
		control.kind = IR_STATEMENT_LOOP_CONTROL
		control.controlKind = kind
		control.targetLoopId = loopId
		control.source = source
		Return control
	End Function

	Function FusionIntLiteral:TCompilerIrLiteral(value:Int, source:TCompilerSourceLocation)
		Local literal:TCompilerIrLiteral = New TCompilerIrLiteral
		literal.kind = IR_EXPRESSION_LITERAL
		literal.semanticType = "Int"
		literal.text = String(value)
		literal.source = source
		Return literal
	End Function

	Function FusionArrayLength:TCompilerIrArrayLength(receiver:TCompilerIrExpression, source:TCompilerSourceLocation)
		Local length:TCompilerIrArrayLength = New TCompilerIrArrayLength
		length.kind = IR_EXPRESSION_ARRAY_LENGTH
		length.semanticType = "Int"
		length.receiver = receiver
		length.source = source
		Return length
	End Function

	Method FusionArrayNew:TCompilerIrArrayNew(arrayType:TArraySemanticType, length:TCompilerIrExpression, source:TCompilerSourceLocation)
		If Not arrayType Or arrayType.rank <> 1 Or Not IsSupportedArrayElementType(arrayType.elementType) Then Return Null
		Local allocation:TCompilerIrArrayNew = New TCompilerIrArrayNew
		allocation.kind = IR_EXPRESSION_ARRAY_NEW
		allocation.semanticType = TypeName(arrayType)
		allocation.source = source
		allocation.elementType = TypeName(arrayType.elementType)
		allocation.elementEncoding = ArrayElementEncoding(arrayType.elementType)
		Local arrayEnum:TCompilerIrEnum = EnumForType(arrayType.elementType)
		If arrayEnum Then allocation.enumId = arrayEnum.enumId
		Local arrayStruct:TCompilerIrStruct = StructForType(arrayType.elementType)
		Local arrayImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(arrayType.elementType)
		If arrayStruct Then
			allocation.structId = arrayStruct.structId
			arrayStruct.arrayInitializerRequired = True
		End If
		If arrayImportedStruct Then allocation.importedStructId = arrayImportedStruct.importedStructId
		allocation.rank = 1
		allocation.dimensions = [length]
		Return allocation
	End Method

	Method FusionArrayElement:TCompilerIrArrayElement(receiver:TCompilerIrExpression, index:TCompilerIrExpression, arrayType:TArraySemanticType, source:TCompilerSourceLocation)
		If Not arrayType Or arrayType.rank <> 1 Or Not IsSupportedArrayElementType(arrayType.elementType) Then Return Null
		Local element:TCompilerIrArrayElement = New TCompilerIrArrayElement
		element.kind = IR_EXPRESSION_ARRAY_ELEMENT
		element.semanticType = TypeName(arrayType.elementType)
		element.source = source
		element.receiver = receiver
		element.indexes = [index]
		element.elementType = element.semanticType
		Local callable:TCallableSemanticType = TCallableSemanticType(arrayType.elementType)
		If callable Then
			element.callableReturnType = TypeName(callable.returnType)
			element.callableParameters = CallableParameters(callable)
			element.callableCallingConvention = callable.callingConvention
		End If
		Local elementStruct:TCompilerIrStruct = StructForType(arrayType.elementType)
		Local elementImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(arrayType.elementType)
		If elementStruct Then element.structId = elementStruct.structId
		If elementImportedStruct Then element.importedStructId = elementImportedStruct.importedStructId
		element.rank = 1
		Return element
	End Method

	Method FusionArraySlice:TCompilerIrArraySlice(receiver:TCompilerIrExpression, upperBound:TCompilerIrExpression, arrayType:TArraySemanticType, source:TCompilerSourceLocation)
		If Not arrayType Or arrayType.rank <> 1 Or Not IsSupportedArrayElementType(arrayType.elementType) Then Return Null
		Local slice:TCompilerIrArraySlice = New TCompilerIrArraySlice
		slice.kind = IR_EXPRESSION_ARRAY_SLICE
		slice.semanticType = TypeName(arrayType)
		slice.source = source
		slice.receiver = receiver
		slice.lowerBound = FusionIntLiteral(0, source)
		slice.upperBound = upperBound
		slice.elementType = TypeName(arrayType.elementType)
		slice.elementEncoding = ArrayElementEncoding(arrayType.elementType)
		Local elementStruct:TCompilerIrStruct = StructForType(arrayType.elementType)
		Local elementImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(arrayType.elementType)
		If elementStruct Then
			slice.structId = elementStruct.structId
			elementStruct.arrayInitializerRequired = True
		End If
		If elementImportedStruct Then slice.importedStructId = elementImportedStruct.importedStructId
		Return slice
	End Method

	Function FusionBinary:TCompilerIrBinary(operatorText:String, left:TCompilerIrExpression, right:TCompilerIrExpression, source:TCompilerSourceLocation)
		Local binary:TCompilerIrBinary = New TCompilerIrBinary
		binary.kind = IR_EXPRESSION_BINARY
		binary.semanticType = "Int"
		binary.operatorText = operatorText
		binary.left = left
		binary.right = right
		binary.source = source
		Return binary
	End Function

	Function FusionNot:TCompilerIrUnary(operand:TCompilerIrExpression, source:TCompilerSourceLocation)
		Local unary:TCompilerIrUnary = New TCompilerIrUnary
		unary.kind = IR_EXPRESSION_UNARY
		unary.semanticType = "Int"
		unary.operatorText = "not"
		unary.operand = operand
		unary.source = source
		Return unary
	End Function

	Method FusionCallableCall:TCompilerIrExpression(boundClosure:TBoundExpression, parameter:TCompilerIrParameter, arguments:TCompilerIrExpression[], source:TCompilerSourceLocation)
		Local closure:TClosureSemanticType = TClosureSemanticType(boundClosure.semanticType)
		Local callable:TCallableSemanticType = TCallableSemanticType(boundClosure.semanticType)
		If closure Then callable = closure.signature
		If Not callable Then Return Null
		Local literal:TBoundFunctionLiteralExpression = TBoundFunctionLiteralExpression(boundClosure)
		If literal And Not literal.captures.length And Not literal.capturesSelf Then
			Local target:TCompilerIrFunction = TCompilerIrFunction(functionsBySymbol.ValueForKey(literal.routine))
			If target Then
				Local direct:TCompilerIrCall = New TCompilerIrCall
				direct.kind = IR_EXPRESSION_CALL
				direct.semanticType = TypeName(callable.returnType)
				direct.source = source
				direct.functionId = target.functionId
				direct.functionName = target.name
				direct.dispatchKind = IR_CALL_DISPATCH_DIRECT
				direct.arguments = arguments
				If target.isClosureInvoke Then direct.arguments = [ManagedDefault("Object", IR_MANAGED_REFERENCE_OBJECT, source)] + arguments
				Return direct
			End If
		End If
		Local routineReference:TBoundRoutineReferenceExpression = TBoundRoutineReferenceExpression(boundClosure)
		If routineReference Then
			Local reference:TCompilerIrCallableReference = CallableReferenceForSymbol(routineReference.routine, callable, source, boundClosure.syntax, routineReference.staticReceiverType, routineReference.typeArguments)
			If reference Then
				Local direct:TCompilerIrCall = New TCompilerIrCall
				direct.kind = IR_EXPRESSION_CALL
				direct.semanticType = TypeName(callable.returnType)
				direct.source = source
				direct.functionId = reference.functionId
				direct.functionAbiName = reference.abiName
				direct.functionName = reference.functionName
				direct.isExternal = reference.isExternal
				direct.dispatchKind = IR_CALL_DISPATCH_DIRECT
				direct.arguments = arguments
				Return direct
			End If
		End If
		If Not closure Then
			Local indirect:TCompilerIrIndirectCall = New TCompilerIrIndirectCall
			indirect.kind = IR_EXPRESSION_INDIRECT_CALL
			indirect.semanticType = TypeName(callable.returnType)
			indirect.source = source
			indirect.callee = FusionSymbolForParameter(parameter, source)
			indirect.returnType = indirect.semanticType
			indirect.parameters = CallableParameters(callable)
			indirect.callingConvention = callable.callingConvention
			indirect.arguments = arguments
			Return indirect
		End If
		Local call:TCompilerIrClosureCall = New TCompilerIrClosureCall
		call.kind = IR_EXPRESSION_CLOSURE_CALL
		call.semanticType = TypeName(callable.returnType)
		call.returnType = call.semanticType
		call.parameters = CallableParameters(callable)
		call.callee = FusionSymbolForParameter(parameter, source)
		call.arguments = arguments
		call.source = source
		Return call
	End Method

	Function FusionCounter:TCompilerIrSymbolReference(stage:TCompilerSequenceFusionStage, source:TCompilerSourceLocation)
		Return FusionSymbol(stage.counterSymbolId, "remaining", "Int", source)
	End Function

	Function FusionState:TCompilerIrSymbolReference(stage:TCompilerSequenceFusionStage, source:TCompilerSourceLocation)
		Return FusionSymbol(stage.stateSymbolId, "skipping", "Int", source)
	End Function

	Function FusionAnyTakeExhausted:TCompilerIrExpression(takes:TCompilerIrSymbolReference[], source:TCompilerSourceLocation)
		Local result:TCompilerIrExpression
		For Local take:TCompilerIrSymbolReference = EachIn takes
			Local exhausted:TCompilerIrExpression = FusionBinary("<=", take, FusionIntLiteral(0, source), source)
			If result Then result = FusionBinary("or", result, exhausted, source) Else result = exhausted
		Next
		Return result
	End Function

	Function FusionStopOrContinue:TCompilerIrStatement[](takes:TCompilerIrSymbolReference[], loop:TCompilerIrForEachArray, source:TCompilerSourceLocation)
		loop.hasContinue = True
		Local continued:TCompilerIrStatement = FusionLoopControl(IR_LOOP_CONTROL_CONTINUE, loop.loopId, source)
		If Not takes.length Then Return [continued]
		loop.hasExit = True
		Local stopped:TCompilerIrStatement = FusionLoopControl(IR_LOOP_CONTROL_EXIT, loop.loopId, source)
		Return [FusionIf(FusionAnyTakeExhausted(takes, source), [stopped], [continued], source)]
	End Function

	Method FusionTerminalDefault:TCompilerIrExpression(plan:TCompilerSequenceFusionPlan, accumulator:TCompilerIrSymbolReference, outputArray:TCompilerIrSymbolReference, source:TCompilerSourceLocation)
		Select plan.terminalKind
			Case SEQUENCE_FUSION_FOLD, SEQUENCE_FUSION_COUNT, SEQUENCE_FUSION_LAST_OR_NONE
				Return accumulator
			Case SEQUENCE_FUSION_ALL
				Return FusionIntLiteral(1, source)
			Case SEQUENCE_FUSION_FIRST_OR_NONE
				Return StructDefault(plan.resultType, source, plan.source.syntax)
			Case SEQUENCE_FUSION_FOR_EACH
				Return Null
			Case SEQUENCE_FUSION_TO_ARRAY
				Return FusionArraySlice(outputArray, accumulator, TArraySemanticType(plan.resultType), source)
			Default
				Return FusionIntLiteral(0, source)
		End Select
	End Method

	Function FusionFinalElementType:TSemanticType(plan:TCompilerSequenceFusionPlan)
		If Not plan Then Return Null
		If plan.stages.length Then Return plan.stages[plan.stages.length - 1].outputType
		Return plan.sourceElementType
	End Function

	Method FusionImportedStructTypeFunction:TCompilerIrImportedStructRoutine(semanticType:TSemanticType, name:String, parameterType:String)
		Local importedStruct:TCompilerIrImportedStruct = ImportedStructForType(semanticType)
		If Not importedStruct Then Return Null
		Local match:TCompilerIrImportedStructRoutine
		For Local routine:TCompilerIrImportedStructRoutine = EachIn importedStruct.routines
			If routine.isMethod Or routine.isConstructor Or routine.name.ToLower() <> name.ToLower() Or routine.parameters.length <> 1 Then Continue
			If routine.returnType.ToLower() <> TypeName(semanticType).ToLower() Or routine.parameters[0].semanticType.ToLower() <> parameterType.ToLower() Then Continue
			If match Then Return Null
			match = routine
		Next
		Return match
	End Method

	Function FusionImportedStructTypeFunctionCall:TCompilerIrCall(routine:TCompilerIrImportedStructRoutine, semanticType:TSemanticType, arguments:TCompilerIrExpression[], source:TCompilerSourceLocation)
		If Not routine Then Return Null
		Local call:TCompilerIrCall = New TCompilerIrCall
		call.kind = IR_EXPRESSION_CALL
		call.semanticType = TypeName(semanticType)
		call.source = source
		call.functionId = routine.routineId
		call.functionName = routine.name
		call.isExternal = True
		call.dispatchKind = IR_CALL_DISPATCH_DIRECT
		call.arguments = arguments
		Return call
	End Function

	Method LowerExpression:TCompilerIrExpression(bound:TBoundExpression)
		If Not bound Then Return Null
		Local expressionOverride:TCompilerIrExpression = TCompilerIrExpression(expressionOverrides.ValueForKey(bound))
		If expressionOverride Then Return expressionOverride
		Local supportedStaticStorage:Int = StaticArrayTypeOf(bound) And (TBoundSymbolExpression(bound) Or TBoundMemberExpression(bound))
		Local routineReference:TBoundRoutineReferenceExpression = TBoundRoutineReferenceExpression(bound)
		Local functionLiteral:TBoundFunctionLiteralExpression = TBoundFunctionLiteralExpression(bound)
		Local callableStorageReference:Int = IsCallableStorageReference(bound)
		Local addressUnary:TBoundUnaryExpression = TBoundUnaryExpression(bound)
		Local callableStorageAddress:Int = addressUnary And addressUnary.operatorText.ToLower() = "varptr" And IsCallableStorageReference(addressUnary.operand)
		Local callableDefaultConversion:TBoundConversionExpression = TBoundConversionExpression(bound)
		If callableDefaultConversion And (callableDefaultConversion.conversionKind <> CONVERSION_DEFAULT_VALUE Or Not TCallableSemanticType(bound.semanticType)) Then callableDefaultConversion = Null
		Local supportedCallableValue:Int = TCallableSemanticType(bound.semanticType) And IsSupportedCallableType(TCallableSemanticType(bound.semanticType))
		Local supportedClosureValue:Int = IsSupportedClosureType(TClosureSemanticType(bound.semanticType))
		If Not IsSupportedValueType(bound.semanticType) And Not supportedCallableValue And Not supportedClosureValue And Not supportedStaticStorage And Not routineReference And Not functionLiteral And Not callableStorageReference And Not callableStorageAddress And Not callableDefaultConversion And Not (IsVoidType(bound.semanticType) And TBoundCallExpression(bound)) Then
			AddUnsupported("BMXC1010", TBccMessages.IrLoweringExpressionTypeOutsideScalarSlice(TypeName(bound.semanticType)), bound.syntax)
			Return Null
		End If

		If routineReference Then Return LowerCallableReference(routineReference)
		If functionLiteral Then Return LowerFunctionLiteral(functionLiteral)
		If callableDefaultConversion Then Return CallableDefault(TCallableSemanticType(bound.semanticType), SourceOf(bound.syntax))

		Local literal:TBoundLiteralExpression = TBoundLiteralExpression(bound)
		If literal Then
			Local canonicalConstant:Int = literal.token And (literal.token.text.ToLower() = "pi" Or (literal.token.kind = TOKEN_INTEGER_LITERAL And literal.token.text.StartsWith("%")))
			If canonicalConstant Then
				Local literalSyntax:TExpressionSyntax = TExpressionSyntax(bound.syntax)
				Local constantValue:TConstantValue
				If literalSyntax Then constantValue = TConstantEvaluator.EvaluateExpressionValue(analysis.model, literalSyntax)
				If constantValue Then
					TConstantEvaluator.NormalizeRadixOperand(constantValue)
					Return LowerConstantDefault(constantValue, bound.semanticType, Null, bound.syntax)
				End If
			End If
			Local resultLiteral:TCompilerIrLiteral = New TCompilerIrLiteral
			InitializeExpression(resultLiteral, IR_EXPRESSION_LITERAL, bound)
			If literal.token Then
				resultLiteral.text = literal.token.text
				If IsStringType(bound.semanticType) Then resultLiteral.stringLiteralId = RegisterStringLiteral(literal.token, bound.syntax).literalId
			End If
			Return resultLiteral
		End If

		Local arrayLiteral:TBoundArrayLiteralExpression = TBoundArrayLiteralExpression(bound)
		If arrayLiteral Then
			Local arrayType:TArraySemanticType = TArraySemanticType(bound.semanticType)
			If Not arrayType Or arrayType.rank <> 1 Then
				AddUnsupported("BMXC1135", TBccMessages.IrLoweringArrayLiteralRequiresOneDimension(), bound.syntax)
				Return Null
			End If
			If Not IsSupportedArrayElementType(arrayType.elementType) Then
				AddUnsupported("BMXC1132", TBccMessages.IrLoweringArrayElementTypeUnsupported(TypeName(arrayType.elementType)), bound.syntax)
				Return Null
			End If
			If Not arrayLiteral.elements.length Then Return ManagedDefault(TypeName(bound.semanticType), IR_MANAGED_REFERENCE_ARRAY, SourceOf(bound.syntax))
			Local resultLiteral:TCompilerIrArrayLiteral = New TCompilerIrArrayLiteral
			InitializeExpression(resultLiteral, IR_EXPRESSION_ARRAY_LITERAL, bound)
			resultLiteral.elementType = TypeName(arrayType.elementType)
			resultLiteral.elementEncoding = ArrayElementEncoding(arrayType.elementType)
			Local literalCallable:TCallableSemanticType = TCallableSemanticType(arrayType.elementType)
			If literalCallable Then
				resultLiteral.callableReturnType = TypeName(literalCallable.returnType)
				resultLiteral.callableParameters = CallableParameters(literalCallable)
				resultLiteral.callableCallingConvention = literalCallable.callingConvention
			End If
			Local literalEnum:TCompilerIrEnum = EnumForType(arrayType.elementType)
			If literalEnum Then resultLiteral.enumId = literalEnum.enumId
			Local literalStruct:TCompilerIrStruct = StructForType(arrayType.elementType)
			Local literalImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(arrayType.elementType)
			If literalStruct Then
				resultLiteral.structId = literalStruct.structId
				literalStruct.arrayInitializerRequired = True
			End If
			If literalImportedStruct Then resultLiteral.importedStructId = literalImportedStruct.importedStructId
			resultLiteral.elements = New TCompilerIrExpression[arrayLiteral.elements.length]
			For Local index:Int = 0 Until arrayLiteral.elements.length
				resultLiteral.elements[index] = LowerExpression(arrayLiteral.elements[index])
				If Not resultLiteral.elements[index] Then Return Null
			Next
			Local result:TCompilerIrExpression = resultLiteral
			' C does not define initializer-expression order. Make the language's
			' left-to-right evaluation order explicit in shared IR before the backend.
			Local materializations:TCompilerIrMaterialize[] = New TCompilerIrMaterialize[resultLiteral.elements.length]
			For Local index:Int = 0 Until resultLiteral.elements.length
				materializations[index] = BeginMaterialization(resultLiteral.elements[index], arrayLiteral.elements[index].syntax)
				If literalCallable Then
					materializations[index].temporaryCallableReturnType = resultLiteral.callableReturnType
					materializations[index].temporaryCallableParameters = resultLiteral.callableParameters
					materializations[index].temporaryCallableCallingConvention = resultLiteral.callableCallingConvention
				End If
				resultLiteral.elements[index] = TemporaryReference(materializations[index], arrayLiteral.elements[index], arrayLiteral.elements[index].syntax, "element")
			Next
			For Local index:Int = resultLiteral.elements.length - 1 To 0 Step -1
				Local materialization:TCompilerIrMaterialize = materializations[index]
				materialization.expression = result
				materialization.semanticType = TypeName(bound.semanticType)
				result = materialization
			Next
			Return result
		End If

		Local selfExpression:TBoundSelfExpression = TBoundSelfExpression(bound)
		If selfExpression Then
			If currentRoutine And currentRoutine.isClosureInvoke Then
				Local selfPlan:TCompilerClosureCapturePlan = CaptureSelfPlan(currentIncomingClosureCapturePlan)
				If selfPlan Then Return CaptureSelfFieldAccess(selfPlan, SourceOf(bound.syntax))
			End If
			If Not currentReceiver Then
				AddUnsupported("BMXC1151", TBccMessages.IrLoweringSelfRequiresInstanceMethod(), bound.syntax)
				Return Null
			End If
			Local selfReference:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
			InitializeExpression(selfReference, IR_EXPRESSION_SYMBOL, bound)
			selfReference.symbolId = currentReceiver.symbolId
			selfReference.name = currentReceiver.name
			selfReference.isByReference = currentReceiver.passingMode = PARAMETER_PASS_VAR
			Return selfReference
		End If

		Local symbol:TBoundSymbolExpression = TBoundSymbolExpression(bound)
		If symbol Then
			If symbol.symbol And symbol.symbol.kind = SYMBOL_FIELD And symbol.receiver Then Return LowerFieldAccess(symbol.receiver, symbol.symbol, bound)
			Return LowerStorageSymbol(symbol.symbol, bound)
		End If

		Local member:TBoundMemberExpression = TBoundMemberExpression(bound)
		If member And member.access And member.access.member And member.access.member.kind = SYMBOL_ENUM_MEMBER Then
			Local enumConstant:TConstantValue = analysis.model.SymbolConstantValue(member.access.member)
			If enumConstant Then Return LowerConstantDefault(enumConstant, member.access.member.declaredType, member.access.member, bound.syntax)
		End If
		If member And member.access And member.access.member And (member.access.member.kind = SYMBOL_GLOBAL Or member.access.member.kind = SYMBOL_CONST) Then
			Local specializationStatic:TCompilerIrExpression = LowerGenericStaticGlobal(member.access, bound)
			Local staticValue:TCompilerIrExpression = specializationStatic
			If Not staticValue Then staticValue = LowerStorageSymbol(member.access.member, bound)
			If Not staticValue Or Not member.receiver Or IsStaticMemberQualifier(member.receiver) Then Return staticValue
			Local loweredQualifier:TCompilerIrExpression = LowerExpression(member.receiver)
			If Not loweredQualifier Then Return Null
			Local qualifierMaterialization:TCompilerIrMaterialize = BeginMaterialization(loweredQualifier, member.receiver.syntax)
			qualifierMaterialization.expression = staticValue
			qualifierMaterialization.semanticType = staticValue.semanticType
			Return qualifierMaterialization
		End If
		If member And StaticArrayTypeOf(member.receiver) Then
			Local staticMemberType:TStaticArraySemanticType = StaticArrayTypeOf(member.receiver)
			If member.access And member.access.member And member.access.member.name.ToLower() = "length" Then
				Local staticLength:TCompilerIrLiteral = New TCompilerIrLiteral
				InitializeExpression(staticLength, IR_EXPRESSION_LITERAL, bound)
				staticLength.text = String(staticMemberType.length)
				Return staticLength
			End If
			AddUnsupported("BMXC1134", TBccMessages.IrLoweringStaticArrayMemberUnsupported(), bound.syntax)
			Return Null
		End If
		If member And IsStringType(member.receiver.semanticType) Then
			If member.access And member.access.member And member.access.member.name.ToLower() = "length" Then
				Local stringLength:TCompilerIrStringLength = New TCompilerIrStringLength
				InitializeExpression(stringLength, IR_EXPRESSION_STRING_LENGTH, bound)
				stringLength.receiver = LowerExpression(member.receiver)
				Return stringLength
			End If
		End If
		If member And Not IsArrayType(member.receiver.semanticType) And member.access And member.access.member And member.access.member.kind = SYMBOL_FIELD Then
			Return LowerFieldAccess(member.receiver, member.access.member, bound)
		End If
		If member And IsArrayType(member.receiver.semanticType) Then
			If member.access And member.access.member And member.access.member.name.ToLower() = "length" Then
				Local arrayLength:TCompilerIrArrayLength = New TCompilerIrArrayLength
				InitializeExpression(arrayLength, IR_EXPRESSION_ARRAY_LENGTH, bound)
				arrayLength.receiver = LowerExpression(member.receiver)
				Return arrayLength
			End If
			AddUnsupported("BMXC1130", TBccMessages.IrLoweringArrayMemberUnsupported(), bound.syntax)
			Return Null
		End If

		Local indexed:TBoundIndexExpression = TBoundIndexExpression(bound)
		If indexed And indexed.access And indexed.access.accessKind = INDEX_ACCESS_OPERATOR And indexed.access.resolvedCall Then
			Local indexCall:TBoundCallExpression = New TBoundCallExpression
			indexCall.boundKind = BOUND_EXPRESSION_CALL
			indexCall.syntax = indexed.syntax
			indexCall.semanticType = indexed.access.resultType
			indexCall.isSynthetic = True
			indexCall.resolvedCall = indexed.access.resolvedCall
			indexCall.receiver = indexed.receiver
			indexCall.arguments = indexed.indexes
			Return LowerExpression(indexCall)
		End If
		If indexed And indexed.access And (indexed.access.accessKind = INDEX_ACCESS_RANGE_STRING Or indexed.access.accessKind = INDEX_ACCESS_RANGE_ARRAY) Then
			Return LowerRangeIndexSlice(indexed, bound)
		End If
		If indexed And indexed.access And indexed.access.accessKind = INDEX_ACCESS_STRING Then
			If indexed.indexes.length <> 1 Then
				AddUnsupported("BMXC1123", TBccMessages.IrLoweringStringIndexRequiresIntegralIndex(), bound.syntax)
				Return Null
			End If
			Local stringElement:TCompilerIrStringElement = New TCompilerIrStringElement
			InitializeExpression(stringElement, IR_EXPRESSION_STRING_ELEMENT, bound)
			stringElement.receiver = LowerExpression(indexed.receiver)
			stringElement.index = LowerExpression(indexed.indexes[0])
			If options And options.debugInstrumentation Then
				stringElement.boundsCheck = True
				result.hasDebugBoundsChecks = True
			End If
			Return stringElement
		End If
		If indexed And indexed.access And indexed.access.accessKind = INDEX_ACCESS_POINTER Then
			Local pointerType:TPointerSemanticType = TPointerSemanticType(indexed.receiver.semanticType)
			If Not pointerType Or indexed.indexes.length <> 1 Or IsVoidType(pointerType.elementType) Or Not IsSupportedPointerElementType(pointerType.elementType) Then
				AddUnsupported("BMXC1206", TBccMessages.IrLoweringPointerIndexUnsupported(), bound.syntax)
				Return Null
			End If
			Local pointerElement:TCompilerIrPointerElement = New TCompilerIrPointerElement
			InitializeExpression(pointerElement, IR_EXPRESSION_POINTER_ELEMENT, bound)
			pointerElement.receiver = LowerExpression(indexed.receiver)
			pointerElement.index = LowerExpression(indexed.indexes[0])
			pointerElement.elementType = TypeName(pointerType.elementType)
			Local pointerStruct:TCompilerIrStruct = StructForType(pointerType.elementType)
			Local pointerImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(pointerType.elementType)
			If pointerStruct Then pointerElement.structId = pointerStruct.structId
			If pointerImportedStruct Then pointerElement.importedStructId = pointerImportedStruct.importedStructId
			If options And options.debugInstrumentation Then
				pointerElement.nullCheck = True
				result.hasDebugPointerChecks = True
			End If
			Return pointerElement
		End If
		If indexed And indexed.access And indexed.access.accessKind = INDEX_ACCESS_STATIC_ARRAY Then
			Local staticIndexedType:TStaticArraySemanticType = StaticArrayTypeOf(indexed.receiver)
			If Not IsSupportedStaticArrayType(staticIndexedType) Or indexed.indexes.length <> 1 Then
				AddUnsupported("BMXC1135", TBccMessages.IrLoweringStaticArrayIndexUnsupported(), bound.syntax)
				Return Null
			End If
			Local staticElement:TCompilerIrArrayElement = New TCompilerIrArrayElement
			InitializeExpression(staticElement, IR_EXPRESSION_ARRAY_ELEMENT, bound)
			staticElement.receiver = LowerExpression(indexed.receiver)
			staticElement.indexes = [LowerExpression(indexed.indexes[0])]
			staticElement.elementType = TypeName(staticIndexedType.elementType)
			Local staticElementStruct:TCompilerIrStruct = StructForType(staticIndexedType.elementType)
			Local staticElementImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(staticIndexedType.elementType)
			If staticElementStruct Then staticElement.structId = staticElementStruct.structId
			If staticElementImportedStruct Then staticElement.importedStructId = staticElementImportedStruct.importedStructId
			staticElement.rank = 1
			staticElement.isStaticArray = True
			If options And options.debugInstrumentation Then
				staticElement.boundsCheckKind = IR_BOUNDS_CHECK_STATIC_ARRAY
				staticElement.boundsLength = staticIndexedType.length
				result.hasDebugBoundsChecks = True
			End If
			Return staticElement
		End If
		If indexed And indexed.access And indexed.access.accessKind = INDEX_ACCESS_ARRAY Then
			Local arrayType:TArraySemanticType = TArraySemanticType(indexed.receiver.semanticType)
			If Not arrayType Or arrayType.rank <= 0 Or indexed.indexes.length <> arrayType.rank Then
				AddUnsupported("BMXC1131", TBccMessages.IrLoweringHeapArrayIndexRankMismatch(), bound.syntax)
				Return Null
			End If
			If Not IsSupportedArrayElementType(arrayType.elementType) Then
				AddUnsupported("BMXC1132", TBccMessages.IrLoweringArrayElementTypeUnsupported(TypeName(arrayType.elementType)), bound.syntax)
				Return Null
			End If
			Local element:TCompilerIrArrayElement = New TCompilerIrArrayElement
			InitializeExpression(element, IR_EXPRESSION_ARRAY_ELEMENT, bound)
			element.receiver = LowerExpression(indexed.receiver)
			element.indexes = New TCompilerIrExpression[indexed.indexes.length]
			For Local arrayIndex:Int = 0 Until indexed.indexes.length
				element.indexes[arrayIndex] = LowerExpression(indexed.indexes[arrayIndex])
				If Not element.indexes[arrayIndex] Then Return Null
			Next
			element.elementType = TypeName(arrayType.elementType)
			Local elementCallable:TCallableSemanticType = TCallableSemanticType(arrayType.elementType)
			If elementCallable Then
				element.callableReturnType = TypeName(elementCallable.returnType)
				element.callableParameters = CallableParameters(elementCallable)
				element.callableCallingConvention = elementCallable.callingConvention
			End If
			Local elementStruct:TCompilerIrStruct = StructForType(arrayType.elementType)
			Local elementImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(arrayType.elementType)
			If elementStruct Then element.structId = elementStruct.structId
			If elementImportedStruct Then element.importedStructId = elementImportedStruct.importedStructId
			element.rank = arrayType.rank
			If options And options.debugInstrumentation Then
				element.boundsCheckKind = IR_BOUNDS_CHECK_DYNAMIC_ARRAY
				result.hasDebugBoundsChecks = True
			End If
			If arrayType.rank > 1 And Not IsStableReceiver(element.receiver) Then
				Local arrayReceiver:TCompilerIrMaterialize = BeginMaterialization(element.receiver, indexed.receiver.syntax)
				element.receiver = TemporaryReference(arrayReceiver, indexed.receiver, indexed.receiver.syntax)
				arrayReceiver.expression = element
				arrayReceiver.semanticType = TypeName(bound.semanticType)
				Return arrayReceiver
			End If
			Return element
		End If

		Local slice:TBoundSliceExpression = TBoundSliceExpression(bound)
		If slice Then
			Local sliceArrayType:TArraySemanticType = TArraySemanticType(slice.receiver.semanticType)
			Local sliceStruct:TCompilerIrStruct
			Local sliceImportedStruct:TCompilerIrImportedStruct
			If sliceArrayType Then
				sliceStruct = StructForType(sliceArrayType.elementType)
				sliceImportedStruct = ImportedStructForType(sliceArrayType.elementType)
			End If
			If sliceArrayType And sliceArrayType.rank = 1 And IsSupportedArrayElementType(sliceArrayType.elementType) Then
				Local arraySlice:TCompilerIrArraySlice = New TCompilerIrArraySlice
				InitializeExpression(arraySlice, IR_EXPRESSION_ARRAY_SLICE, bound)
				arraySlice.elementType = TypeName(sliceArrayType.elementType)
				arraySlice.elementEncoding = ArrayElementEncoding(sliceArrayType.elementType)
				If sliceStruct Then
					arraySlice.structId = sliceStruct.structId
					sliceStruct.arrayInitializerRequired = True
				End If
				If sliceImportedStruct Then arraySlice.importedStructId = sliceImportedStruct.importedStructId
				Local loweredArrayReceiver:TCompilerIrExpression = LowerExpression(slice.receiver)
				If Not loweredArrayReceiver Then Return Null
				arraySlice.receiver = loweredArrayReceiver
				If slice.lowerBound Then arraySlice.lowerBound = LowerExpression(slice.lowerBound) Else arraySlice.lowerBound = ScalarDefault("Int", SourceOf(bound.syntax))
				If Not arraySlice.lowerBound Then Return Null
				If slice.upperBound Then
					arraySlice.upperBound = LowerExpression(slice.upperBound)
					If Not arraySlice.upperBound Then Return Null
				Else
					arraySlice.upperBoundOmitted = True
				End If
				arraySlice.lowerFromEnd = slice.lowerFromEnd
				arraySlice.upperFromEnd = slice.upperFromEnd
				If IsStableReceiver(loweredArrayReceiver) Then Return arraySlice
				Local arrayReceiver:TCompilerIrMaterialize = BeginMaterialization(loweredArrayReceiver, slice.receiver.syntax)
				arraySlice.receiver = TemporaryReference(arrayReceiver, slice.receiver, slice.receiver.syntax)
				arrayReceiver.expression = arraySlice
				arrayReceiver.semanticType = TypeName(bound.semanticType)
				Return arrayReceiver
			End If
			If Not IsStringType(slice.receiver.semanticType) Then
				AddUnsupported("BMXC1210", TBccMessages.IrLoweringSliceReceiverTypeUnsupported(TypeName(slice.receiver.semanticType)), bound.syntax)
				Return Null
			End If
			Local stringSlice:TCompilerIrStringSlice = New TCompilerIrStringSlice
			InitializeExpression(stringSlice, IR_EXPRESSION_STRING_SLICE, bound)
			Local loweredReceiver:TCompilerIrExpression = LowerExpression(slice.receiver)
			If Not loweredReceiver Then Return Null
			stringSlice.receiver = loweredReceiver
			If slice.lowerBound Then
				stringSlice.lowerBound = LowerExpression(slice.lowerBound)
			Else
				stringSlice.lowerBound = ScalarDefault("Int", SourceOf(bound.syntax))
			End If
			If Not stringSlice.lowerBound Then Return Null
			If slice.upperBound Then
				stringSlice.upperBound = LowerExpression(slice.upperBound)
				If Not stringSlice.upperBound Then Return Null
			Else
				stringSlice.upperBoundOmitted = True
			End If
			stringSlice.lowerFromEnd = slice.lowerFromEnd
			stringSlice.upperFromEnd = slice.upperFromEnd
			If IsStableReceiver(loweredReceiver) Then Return stringSlice

			' An omitted or from-end bound reads the receiver length as well as passing
			' the receiver to bbStringSlice. Preserve BlitzMax's single evaluation
			' rule explicitly in IR rather than relying on backend expression text.
			Local sliceReceiver:TCompilerIrMaterialize = BeginMaterialization(loweredReceiver, slice.receiver.syntax)
			stringSlice.receiver = TemporaryReference(sliceReceiver, slice.receiver, slice.receiver.syntax)
			sliceReceiver.expression = stringSlice
			sliceReceiver.semanticType = TypeName(bound.semanticType)
			Return sliceReceiver
		End If

		Local call:TBoundCallExpression = TBoundCallExpression(bound)
		If call Then
			Local structOperands:TBoundExpression[] = TExpressionBinder.DefaultStructComparatorOperands(call)
			If structOperands.length Then Return LowerStructComparison("struct-compare", structOperands[0], structOperands[1], bound)
			Local fusedSequence:TCompilerIrExpression = TryLowerSequenceTerminal(call, bound)
			If fusedSequence Then Return fusedSequence
			If call.resolvedCall And Not call.resolvedCall.routine And (TCallableSemanticType(call.callee.semanticType) Or TClosureSemanticType(call.callee.semanticType)) Then Return LowerIndirectCall(call, bound)
			Local enumIntrinsic:TCompilerIrExpression = LowerEnumIntrinsicCall(call, bound)
			If enumIntrinsic Then Return enumIntrinsic
			Local superReceiver:TBoundSelfExpression = TBoundSelfExpression(call.receiver)
			Local isSuperCall:Int = superReceiver And superReceiver.isSuper
			Local receiverInterface:TCompilerIrInterface
			If call.receiver Then receiverInterface = InterfaceForType(call.receiver.semanticType)
			Local interfaceMethod:TCompilerIrInterfaceMethod
			If call.resolvedCall And receiverInterface Then
				Local methodMap:TMap = TMap(interfaceMethodsByInterface.ValueForKey(receiverInterface))
				If methodMap Then interfaceMethod = TCompilerIrInterfaceMethod(methodMap.ValueForKey(call.resolvedCall.routine))
				If Not interfaceMethod And call.resolvedCall.routine Then interfaceMethod = GenericInterfaceMethodForCall(receiverInterface, call.resolvedCall)
				' A closed generic Interface can inherit an ordinary Interface whose
				' method table remains independently owned. Dispatch an inherited
				' selector through that declaring Interface rather than requiring the
				' generic specialization to republish the ordinary table layout.
				If Not interfaceMethod And call.resolvedCall.routine And call.resolvedCall.routine.containingScope Then
					Local declaringInterfaceSymbol:TSymbol = call.resolvedCall.routine.containingScope.owner
					If declaringInterfaceSymbol And declaringInterfaceSymbol.kind = SYMBOL_INTERFACE And Not declaringInterfaceSymbol.genericArity Then
						Local declaringInterface:TCompilerIrInterface = EnsureInterfaceShell(declaringInterfaceSymbol)
						If declaringInterface Then
							Local declaringMethodMap:TMap = TMap(interfaceMethodsByInterface.ValueForKey(declaringInterface))
							If declaringMethodMap Then interfaceMethod = TCompilerIrInterfaceMethod(declaringMethodMap.ValueForKey(call.resolvedCall.routine))
							If Not interfaceMethod Then interfaceMethod = GenericInterfaceMethodForCall(declaringInterface, call.resolvedCall)
							If interfaceMethod Then receiverInterface = declaringInterface
						End If
					End If
				End If
			End If
			If interfaceMethod Then
				If isSuperCall And superReceiver.qualifiedSuperType Then Return LowerInterfaceSuperCall(call, receiverInterface, interfaceMethod, bound)
				Return LowerInterfaceCall(call, receiverInterface, interfaceMethod, bound)
			End If
			Local target:TCompilerIrFunction
			Local externalTarget:TCompilerIrExternalFunction
			Local importedTarget:TCompilerIrImportedMethod
			Local importedStructTarget:TCompilerIrImportedStructRoutine
			Local importedObjectSlotKind:Int
			Local sourceRequirementSlot:TCompilerIrClassFunctionSlot
			If call.resolvedCall Then
				target = TCompilerIrFunction(functionsBySymbol.ValueForKey(call.resolvedCall.routine))
				If Not target And call.receiver Then
					Local sourceRequirementClass:TCompilerIrClass = ClassForType(call.receiver.semanticType)
					If sourceRequirementClass Then
						sourceRequirementSlot = ClassRequirementSlot(sourceRequirementClass, call.resolvedCall.routine)
						If sourceRequirementSlot Then target = FunctionById(sourceRequirementSlot.functionId)
					End If
				End If
				If Not target Then externalTarget = GenericRoutineFunction(call)
				Local resolvedOwner:TSymbol
				If call.resolvedCall.routine And call.resolvedCall.routine.containingScope Then resolvedOwner = call.resolvedCall.routine.containingScope.owner
				If Not target And Not externalTarget And call.receiver And (IsStringType(call.receiver.semanticType) Or IsArrayType(call.receiver.semanticType)) Then externalTarget = ImportedDirectMethod(call.resolvedCall.routine, call.receiver.semanticType, bound.syntax)
				If Not target And Not externalTarget And resolvedOwner And resolvedOwner.kind = SYMBOL_STRUCT Then
					Local genericReceiverStruct:TCompilerIrImportedStruct
					If call.receiver Then genericReceiverStruct = TCompilerIrImportedStruct(genericStructsByTypeName.ValueForKey(TypeName(call.receiver.semanticType).ToLower()))
					If Not genericReceiverStruct And call.staticReceiverType Then genericReceiverStruct = TCompilerIrImportedStruct(genericStructsByTypeName.ValueForKey(TypeName(call.staticReceiverType).ToLower()))
					If genericReceiverStruct Then
						importedStructTarget = GenericImportedStructRoutine(genericReceiverStruct, call.resolvedCall.routine, call.resolvedCall)
					Else If resolvedOwner.isImported Then
						importedStructTarget = ImportedStructRoutine(call.resolvedCall.routine, bound.syntax)
					End If
				End If
				If Not target And Not externalTarget And call.receiver And IsObjectReferenceType(call.receiver.semanticType) Then importedObjectSlotKind = ObjectSlotKind(call.resolvedCall.routine)
				If Not target And Not externalTarget And isSuperCall And importedObjectSlotKind <> IR_OBJECT_SLOT_NONE Then
					' Reserved Object slots are virtual for ordinary receiver
					' calls, but Super selects the bound base implementation.
					externalTarget = ImportedDirectMethod(call.resolvedCall.routine, call.receiver.semanticType, bound.syntax, True)
					If externalTarget Then importedObjectSlotKind = IR_OBJECT_SLOT_NONE
				End If
				If Not target And Not externalTarget And Not importedStructTarget And importedObjectSlotKind = IR_OBJECT_SLOT_NONE And call.receiver Then
					Local genericReceiverClass:TCompilerIrImportedClass = ImportedClassForType(call.receiver.semanticType)
					If Not genericReceiverClass Or Not genericReceiverClass.isGenericSpecialization Then genericReceiverClass = GenericImportedBaseForType(call.receiver.semanticType, resolvedOwner)
					If genericReceiverClass And genericReceiverClass.isGenericSpecialization Then
						importedTarget = GenericImportedMethodForCall(genericReceiverClass, call.resolvedCall)
					Else
						importedTarget = ImportedMethod(call.resolvedCall.routine, bound.syntax)
					End If
				End If
				If Not target And Not externalTarget And Not importedStructTarget And importedObjectSlotKind = IR_OBJECT_SLOT_NONE And Not importedTarget And call.staticReceiverType Then
					Local genericStaticClass:TCompilerIrImportedClass = ImportedClassForType(call.staticReceiverType)
					If genericStaticClass And genericStaticClass.isGenericSpecialization Then importedTarget = GenericImportedMethodForCall(genericStaticClass, call.resolvedCall)
				End If
				If Not target And Not importedStructTarget And importedObjectSlotKind = IR_OBJECT_SLOT_NONE And Not importedTarget And Not externalTarget Then externalTarget = ExternalFunction(call.resolvedCall.routine, bound.syntax)
			End If
			If Not target And Not importedStructTarget And importedObjectSlotKind = IR_OBJECT_SLOT_NONE And Not importedTarget And Not externalTarget Then
				If isSuperCall Then
					AddUnsupported("BMXC1152", TBccMessages.IrLoweringSuperMethodRequiresSourceBaseImplementation(), bound.syntax)
					Return Null
				End If
				Local unresolvedCallName:String = "<unresolved>"
				If call.resolvedCall And call.resolvedCall.routine Then unresolvedCallName = call.resolvedCall.routine.QualifiedName()
				Local unresolvedReceiverType:String = "<none>"
				If call.receiver And call.receiver.semanticType Then unresolvedReceiverType = TypeName(call.receiver.semanticType)
				AddUnsupported("BMXC1012", TBccMessages.IrLoweringCallTargetUnsupported(unresolvedCallName, unresolvedReceiverType), bound.syntax)
				Return Null
			End If
			If target And target.lifecycleKind <> IR_LIFECYCLE_NONE Then
				AddUnsupported("BMXC1153", TBccMessages.IrLoweringLifecycleCallRequiresDedicatedOperation(), bound.syntax)
				Return Null
			End If
			Local resultCall:TCompilerIrCall = New TCompilerIrCall
			InitializeExpression(resultCall, IR_EXPRESSION_CALL, bound)
			Local receiverMaterialization:TCompilerIrMaterialize
			If target Then
				resultCall.functionId = target.functionId
				resultCall.functionName = target.name
				If call.receiver And Not target.isMethod And target.ownerClassId.length Then
					Local receiverClass:TCompilerIrClass = ClassForType(call.receiver.semanticType)
					If Not receiverClass Or Not target.classSlotId.length Then
						AddUnsupported("BMXC1150", TBccMessages.IrLoweringObjectQualifiedTypeFunctionSourceSlotMissing(), bound.syntax)
						Return Null
					End If
					resultCall.dispatchKind = IR_CALL_DISPATCH_TYPE_FUNCTION
					resultCall.classId = receiverClass.classId
					resultCall.classSlotId = target.classSlotId
					Local loweredTypeFunctionReceiver:TCompilerIrExpression = LowerExpression(call.receiver)
					If Not loweredTypeFunctionReceiver Then Return Null
					If IsStableReceiver(loweredTypeFunctionReceiver) Then
						resultCall.receiver = loweredTypeFunctionReceiver
					Else
						receiverMaterialization = BeginMaterialization(loweredTypeFunctionReceiver, bound.syntax)
						resultCall.receiver = TemporaryReference(receiverMaterialization, call.receiver, bound.syntax)
					End If
				Else If isSuperCall Then
					If Not target.isMethod Then
						AddUnsupported("BMXC1152", TBccMessages.IrLoweringSuperDispatchRequiresInstanceMethod(), bound.syntax)
						Return Null
					End If
					Local dispatchClass:TCompilerIrClass = ActiveSuperDispatchClass()
					If Not dispatchClass Or Not dispatchClass.baseClassId.length Then
						AddUnsupported("BMXC1152", TBccMessages.IrLoweringSuperDispatchSourceBaseLayoutMissing(), bound.syntax)
						Return Null
					End If
					resultCall.dispatchKind = IR_CALL_DISPATCH_SUPER
					resultCall.receiver = LowerExpression(call.receiver)
					If Not resultCall.receiver Then Return Null
					resultCall.classId = dispatchClass.classId
					resultCall.classSlotId = target.classSlotId
					resultCall.objectSlotKind = target.objectSlotKind
				Else If target.isMethod Then
					If Not call.receiver Then
						AddUnsupported("BMXC1150", TBccMessages.IrLoweringMethodCallReceiverMissing(), bound.syntax)
						Return Null
					End If
					Local previousPreserveStructReceiver:Int = preserveStructLValue
					If target.ownerStructId.length Then preserveStructLValue = True
					Local loweredReceiver:TCompilerIrExpression = LowerExpression(call.receiver)
					preserveStructLValue = previousPreserveStructReceiver
					If Not loweredReceiver Then Return Null
					If target.ownerStructId.length Then
						resultCall.dispatchKind = IR_CALL_DISPATCH_STRUCT
						Local address:TCompilerIrAddressOf = New TCompilerIrAddressOf
						address.kind = IR_EXPRESSION_ADDRESS_OF
						address.semanticType = loweredReceiver.semanticType
						address.source = loweredReceiver.source
						If IsAddressableExpression(loweredReceiver) Then
							address.operand = loweredReceiver
							resultCall.receiver = address
						Else
							receiverMaterialization = BeginMaterialization(loweredReceiver, bound.syntax)
							address.operand = TemporaryReference(receiverMaterialization, call.receiver, bound.syntax)
							resultCall.receiver = address
						End If
					Else
						Local receiverClass:TCompilerIrClass = ClassForType(call.receiver.semanticType)
						If options And CompilerEmbeddedTarget(options.targetPlatform) And (target.isFinal Or (receiverClass And receiverClass.isFinal)) Then
							resultCall.dispatchKind = IR_CALL_DISPATCH_EXACT
						Else
							resultCall.dispatchKind = IR_CALL_DISPATCH_VIRTUAL
						End If
						If IsStableReceiver(loweredReceiver) Then
							resultCall.receiver = loweredReceiver
						Else
							receiverMaterialization = BeginMaterialization(loweredReceiver, bound.syntax)
							resultCall.receiver = TemporaryReference(receiverMaterialization, call.receiver, bound.syntax)
						End If
						If receiverClass Then resultCall.classId = receiverClass.classId Else resultCall.classId = target.ownerClassId
						If sourceRequirementSlot Then resultCall.classSlotId = sourceRequirementSlot.slotId Else resultCall.classSlotId = target.classSlotId
						resultCall.objectSlotKind = target.objectSlotKind
					End If
				End If
			Else If importedStructTarget Then
				If importedStructTarget.isConstructor Then
					AddUnsupported("BMXC1153", TBccMessages.IrLoweringImportedStructConstructorRequiresStructNew(), bound.syntax)
					Return Null
				End If
				resultCall.functionId = importedStructTarget.routineId
				resultCall.functionName = importedStructTarget.name
				resultCall.isExternal = True
				If importedStructTarget.isMethod Then
					If Not call.receiver Then
						AddUnsupported("BMXC1150", TBccMessages.IrLoweringImportedStructMethodReceiverMissing(), bound.syntax)
						Return Null
					End If
					resultCall.dispatchKind = IR_CALL_DISPATCH_STRUCT
					Local previousPreserveImportedStructReceiver:Int = preserveStructLValue
					preserveStructLValue = True
					Local loweredImportedReceiver:TCompilerIrExpression = LowerExpression(call.receiver)
					preserveStructLValue = previousPreserveImportedStructReceiver
					If Not loweredImportedReceiver Then Return Null
					Local importedAddress:TCompilerIrAddressOf = New TCompilerIrAddressOf
					importedAddress.kind = IR_EXPRESSION_ADDRESS_OF
					importedAddress.semanticType = loweredImportedReceiver.semanticType
					importedAddress.source = loweredImportedReceiver.source
					If IsAddressableExpression(loweredImportedReceiver) Then
						importedAddress.operand = loweredImportedReceiver
						resultCall.receiver = importedAddress
					Else
						receiverMaterialization = BeginMaterialization(loweredImportedReceiver, bound.syntax)
						importedAddress.operand = TemporaryReference(receiverMaterialization, call.receiver, bound.syntax)
						resultCall.receiver = importedAddress
					End If
				End If
			Else If importedTarget Or importedObjectSlotKind <> IR_OBJECT_SLOT_NONE Then
				If importedTarget And importedTarget.isTypeFunction And Not call.receiver Then
					resultCall.functionId = importedTarget.methodId
					resultCall.functionName = importedTarget.name
					resultCall.isExternal = True
				Else If Not call.receiver Then
					AddUnsupported("BMXC1173", TBccMessages.IrLoweringImportedVirtualMethodReceiverMissing(), bound.syntax)
					Return Null
				Else
				Local sourceReceiverClass:TCompilerIrClass = ClassForType(call.receiver.semanticType)
				Local receiverClass:TCompilerIrImportedClass
				If Not sourceReceiverClass Then receiverClass = ImportedClassForType(call.receiver.semanticType)
				If Not sourceReceiverClass And Not receiverClass And IsBuiltinObjectType(call.receiver.semanticType) Then
					Local objectOwner:TSymbol
					If call.resolvedCall.routine.containingScope Then objectOwner = call.resolvedCall.routine.containingScope.owner
					receiverClass = EnsureImportedClass(objectOwner)
				End If
				If Not sourceReceiverClass And Not receiverClass Then
					AddUnsupported("BMXC1173", TBccMessages.IrLoweringImportedVirtualMethodReceiverAbiMissing(), bound.syntax)
					Return Null
				End If
				If importedTarget Then
					resultCall.functionId = importedTarget.methodId
					resultCall.functionName = importedTarget.name
					If importedTarget.isTypeFunction Then
						resultCall.dispatchKind = IR_CALL_DISPATCH_TYPE_FUNCTION
						If sourceReceiverClass Then resultCall.classId = sourceReceiverClass.classId Else resultCall.classId = receiverClass.importedClassId
						resultCall.classSlotId = importedTarget.slotName
					Else If sourceReceiverClass Then
						Local inheritedSlot:TCompilerIrClassFunctionSlot = SourceClassImportedSlot(sourceReceiverClass, importedTarget)
						If Not inheritedSlot Then
							AddUnsupported("BMXC1173", TBccMessages.IrLoweringImportedMethodInheritedSlotMissing(importedTarget.name, sourceReceiverClass.semanticType, importedTarget.declaringImportedClassId, sourceReceiverClass.baseImportedClassId), bound.syntax)
							Return Null
						End If
						resultCall.classSlotId = inheritedSlot.slotId
					Else
						resultCall.classSlotId = importedTarget.methodId
					End If
				Else
					resultCall.functionName = call.resolvedCall.routine.name
					resultCall.objectSlotKind = importedObjectSlotKind
				End If
				If importedTarget And importedTarget.isTypeFunction Then
					' The class and Type Function slot were selected above.
				Else If isSuperCall Then
					If Not importedTarget Then
						AddUnsupported("BMXC1152", TBccMessages.IrLoweringImportedSuperDispatchImplementationMissing(), bound.syntax)
						Return Null
					End If
					resultCall.dispatchKind = IR_CALL_DISPATCH_SUPER
					resultCall.classId = importedTarget.declaringImportedClassId
					resultCall.classSlotId = importedTarget.methodId
				Else If sourceReceiverClass Then
					resultCall.dispatchKind = IR_CALL_DISPATCH_VIRTUAL
					resultCall.classId = sourceReceiverClass.classId
				Else
					resultCall.dispatchKind = IR_CALL_DISPATCH_IMPORTED_VIRTUAL
					resultCall.classId = receiverClass.importedClassId
				End If
				Local loweredReceiver:TCompilerIrExpression = LowerExpression(call.receiver)
				If Not loweredReceiver Then Return Null
				If IsStableReceiver(loweredReceiver) Then
					resultCall.receiver = loweredReceiver
				Else
					receiverMaterialization = BeginMaterialization(loweredReceiver, bound.syntax)
					resultCall.receiver = TemporaryReference(receiverMaterialization, call.receiver, bound.syntax)
				End If
				End If
			Else
				resultCall.functionId = externalTarget.functionId
				resultCall.functionName = externalTarget.sourceName
				resultCall.isExternal = True
				If call.receiver And call.resolvedCall And call.resolvedCall.routine And Not IsInstanceMethodSymbol(call.resolvedCall.routine) And call.resolvedCall.routine.containingScope And call.resolvedCall.routine.containingScope.owner And call.resolvedCall.routine.containingScope.owner.kind = SYMBOL_TYPE Then
					Local sourceTypeFunctionClass:TCompilerIrClass = ClassForType(call.receiver.semanticType)
					Local importedTypeFunctionClass:TCompilerIrImportedClass
					If Not sourceTypeFunctionClass Then importedTypeFunctionClass = ImportedClassForType(call.receiver.semanticType)
					Local typeFunctionSlot:TCompilerIrClassFunctionSlot = TCompilerIrClassFunctionSlot(slotsByRoutineSymbol.ValueForKey(call.resolvedCall.routine))
					If Not typeFunctionSlot Or typeFunctionSlot.isMethod Or (Not sourceTypeFunctionClass And Not importedTypeFunctionClass) Then
						AddUnsupported("BMXC1150", TBccMessages.IrLoweringObjectQualifiedImportedTypeFunctionSlotMissing(), bound.syntax)
						Return Null
					End If
					resultCall.dispatchKind = IR_CALL_DISPATCH_TYPE_FUNCTION
					If sourceTypeFunctionClass Then resultCall.classId = sourceTypeFunctionClass.classId Else resultCall.classId = importedTypeFunctionClass.importedClassId
					resultCall.classSlotId = typeFunctionSlot.slotId
					Local loweredImportedTypeFunctionReceiver:TCompilerIrExpression = LowerExpression(call.receiver)
					If Not loweredImportedTypeFunctionReceiver Then Return Null
					If IsStableReceiver(loweredImportedTypeFunctionReceiver) Then
						resultCall.receiver = loweredImportedTypeFunctionReceiver
					Else
						receiverMaterialization = BeginMaterialization(loweredImportedTypeFunctionReceiver, bound.syntax)
						resultCall.receiver = TemporaryReference(receiverMaterialization, call.receiver, bound.syntax)
					End If
				End If
			End If
			Local argumentsSucceeded:Int
			resultCall.arguments = LowerResolvedArguments(call.arguments, call.resolvedCall.routine, bound.syntax, argumentsSucceeded, call.resolvedCall)
			If Not argumentsSucceeded Then Return Null
			If externalTarget And (externalTarget.isGenericMethod Or externalTarget.isDirectMethod) Then
				If Not call.receiver Then
					AddUnsupported("BMXC1150", TBccMessages.IrLoweringDirectOrGenericMethodReceiverMissing(), bound.syntax)
					Return Null
				End If
				Local previousPreserveGenericStructReceiver:Int = preserveStructLValue
				If externalTarget.isGenericStructMethod Then preserveStructLValue = True
				Local receiverArgument:TCompilerIrExpression = LowerExpression(call.receiver)
				preserveStructLValue = previousPreserveGenericStructReceiver
				If Not receiverArgument Then Return Null
				If externalTarget.isGenericStructMethod Then
					Local receiverAddress:TCompilerIrAddressOf = New TCompilerIrAddressOf
					receiverAddress.kind = IR_EXPRESSION_ADDRESS_OF
					receiverAddress.semanticType = receiverArgument.semanticType
					receiverAddress.source = receiverArgument.source
					If IsAddressableExpression(receiverArgument) Then
						receiverAddress.operand = receiverArgument
						receiverArgument = receiverAddress
					Else
						Local genericStructMaterialization:TCompilerIrMaterialize = BeginMaterialization(receiverArgument, bound.syntax)
						receiverAddress.operand = TemporaryReference(genericStructMaterialization, call.receiver, bound.syntax)
						genericStructMaterialization.expression = resultCall
						genericStructMaterialization.semanticType = resultCall.semanticType
						receiverArgument = receiverAddress
						receiverMaterialization = genericStructMaterialization
					End If
				Else If externalTarget.parameters.length And externalTarget.parameters[0].semanticType.length And receiverArgument.semanticType.ToLower() <> externalTarget.parameters[0].semanticType.ToLower() Then
					Local genericReceiverUpcast:TCompilerIrConversion = New TCompilerIrConversion
					genericReceiverUpcast.kind = IR_EXPRESSION_CONVERSION
					genericReceiverUpcast.semanticType = externalTarget.parameters[0].semanticType
					genericReceiverUpcast.source = receiverArgument.source
					genericReceiverUpcast.conversionKind = CONVERSION_REFERENCE
					genericReceiverUpcast.implicitConversion = True
					genericReceiverUpcast.operand = receiverArgument
					receiverArgument = genericReceiverUpcast
				End If
				resultCall.arguments = [receiverArgument] + resultCall.arguments
			End If
			Local resolvedParameters:TCompilerIrParameter[]
			If externalTarget Then resolvedParameters = externalTarget.parameters
			Local sequencedCall:TCompilerIrExpression = SequenceResolvedArguments(resultCall, resultCall.arguments, call.resolvedCall.routine, bound.syntax, resolvedParameters)
			If receiverMaterialization Then
				receiverMaterialization.expression = sequencedCall
				receiverMaterialization.semanticType = resultCall.semanticType
				Return receiverMaterialization
			End If
			Return sequencedCall
		End If

		Local unary:TBoundUnaryExpression = TBoundUnaryExpression(bound)
		If unary Then
			If unary.resolvedCall Then Return LowerResolvedOperatorCall(unary.resolvedCall, unary.operand, New TBoundExpression[0], bound)
			Local foldedStringIntrinsic:TCompilerIrExpression = LowerFoldedStringIntrinsic(unary, bound)
			If foldedStringIntrinsic Then Return foldedStringIntrinsic
			If unary.operatorText.ToLower() = "sizeof" Or unary.operatorText.ToLower() = "alignof" Then
				Local typeMeasure:TCompilerIrUnary = New TCompilerIrUnary
				InitializeExpression(typeMeasure, IR_EXPRESSION_UNARY, bound)
				typeMeasure.operatorText = unary.operatorText
				Local measuredType:TSemanticType = unary.operandSemanticType
				If Not measuredType And unary.operand Then measuredType = unary.operand.semanticType
				If Not measuredType Then
					AddUnsupported("BMXC1210", TBccMessages.IrLoweringResolvedOperandType(unary.operatorText), bound.syntax)
					Return Null
				End If
				typeMeasure.measureType = TypeName(measuredType)
				Return typeMeasure
			End If
			If unary.operatorText.ToLower() = "varptr" Then
				Local addressed:TCompilerIrExpression = LowerExpression(unary.operand)
				If Not addressed Then Return Null
				If Not IsAddressableExpression(addressed) Then
					AddUnsupported("BMXC1120", TBccMessages.IrLoweringVarPtrOperandNotAddressable(), bound.syntax)
					Return Null
				End If
				Local address:TCompilerIrAddressOf = New TCompilerIrAddressOf
				InitializeExpression(address, IR_EXPRESSION_ADDRESS_OF, bound)
				address.operand = addressed
				Return address
			End If
			If unary.operatorText.ToLower() = "stackalloc" Then
				Local stackAllocation:TCompilerIrUnary = New TCompilerIrUnary
				InitializeExpression(stackAllocation, IR_EXPRESSION_UNARY, bound)
				stackAllocation.operatorText = unary.operatorText
				stackAllocation.operand = LowerExpression(unary.operand)
				Return stackAllocation
			End If
			If TCallableSemanticType(unary.operand.semanticType) Then
				If unary.operatorText.ToLower() = "not" Then Return CallableTruth(unary.operand, True, bound.syntax)
				AddUnsupported("BMXC1186", TBccMessages.IrLoweringCallableUnaryOperationUnsupported(unary.operatorText), bound.syntax)
				Return Null
			End If
			If TClosureSemanticType(unary.operand.semanticType) Then
				If unary.operatorText.ToLower() = "not" Then Return ManagedTruth(unary.operand, True, bound.syntax, IR_MANAGED_REFERENCE_CLOSURE)
				AddUnsupported("BMXC1243", TBccMessages.IrLoweringClosureUnaryOperationUnsupported(unary.operatorText), bound.syntax)
				Return Null
			End If
			If IsObjectReferenceType(unary.operand.semanticType) Or IsObjectReferenceType(bound.semanticType) Then
				If unary.operatorText.ToLower() = "not" Then Return ManagedTruth(unary.operand, True, bound.syntax, IR_MANAGED_REFERENCE_OBJECT)
				AddUnsupported("BMXC1147", TBccMessages.IrLoweringObjectUnaryOperationUnsupported(unary.operatorText), bound.syntax)
				Return Null
			End If
			If IsArrayType(unary.operand.semanticType) Or IsArrayType(bound.semanticType) Then
				If unary.operatorText.ToLower() = "not" Then Return ManagedTruth(unary.operand, True, bound.syntax, IR_MANAGED_REFERENCE_ARRAY)
				If unary.operatorText.ToLower() = "len" Then
					Local unaryArrayLength:TCompilerIrArrayLength = New TCompilerIrArrayLength
					InitializeExpression(unaryArrayLength, IR_EXPRESSION_ARRAY_LENGTH, bound)
					unaryArrayLength.receiver = LowerExpression(unary.operand)
					If Not unaryArrayLength.receiver Then Return Null
					Return unaryArrayLength
				End If
				AddUnsupported("BMXC1133", TBccMessages.IrLoweringArrayUnaryOperationUnsupported(unary.operatorText), bound.syntax)
				Return Null
			End If
			If IsStringType(unary.operand.semanticType) Or IsStringType(bound.semanticType) Then
				If unary.operatorText.ToLower() = "not" Then Return ManagedTruth(unary.operand, True, bound.syntax)
				If unary.operatorText.ToLower() = "len" Then
					Local unaryStringLength:TCompilerIrStringLength = New TCompilerIrStringLength
					InitializeExpression(unaryStringLength, IR_EXPRESSION_STRING_LENGTH, bound)
					unaryStringLength.receiver = LowerExpression(unary.operand)
					Return unaryStringLength
				End If
				If unary.operatorText.ToLower() = "asc" Then
					Local stringAsc:TCompilerIrStringAsc = New TCompilerIrStringAsc
					InitializeExpression(stringAsc, IR_EXPRESSION_STRING_ASC, bound)
					stringAsc.receiver = LowerExpression(unary.operand)
					Return stringAsc
				End If
				If unary.operatorText.ToLower() = "chr" Then
					Local stringChr:TCompilerIrStringChr = New TCompilerIrStringChr
					InitializeExpression(stringChr, IR_EXPRESSION_STRING_CHR, bound)
					stringChr.codePoint = LowerExpression(unary.operand)
					Return stringChr
				End If
				AddUnsupported("BMXC1123", TBccMessages.IrLoweringStringUnaryOperationUnsupported(unary.operatorText), bound.syntax)
				Return Null
			End If
			If IsPointerType(unary.operand.semanticType) Or IsPointerType(bound.semanticType) Then
				If unary.operatorText.ToLower() = "not" Then
					Local pointerTruth:TCompilerIrPointerTruth = New TCompilerIrPointerTruth
					InitializeExpression(pointerTruth, IR_EXPRESSION_POINTER_TRUTH, bound)
					pointerTruth.operand = LowerExpression(unary.operand)
					pointerTruth.negate = True
					Return pointerTruth
				End If
				AddUnsupported("BMXC1120", TBccMessages.IrLoweringPointerUnaryOperationRequiresExplicitIr(), bound.syntax)
				Return Null
			End If
			If StructForType(unary.operand.semanticType) Or ImportedStructForType(unary.operand.semanticType) Then
				If unary.operatorText.ToLower() = "not" Then Return StructTruth(True, bound.syntax)
				AddUnsupported("BMXC1217", TBccMessages.IrLoweringStructUnaryOperationRequiresResolvedOperator(unary.operatorText), bound.syntax)
				Return Null
			End If
			Local resultUnary:TCompilerIrUnary = New TCompilerIrUnary
			InitializeExpression(resultUnary, IR_EXPRESSION_UNARY, bound)
			resultUnary.operatorText = unary.operatorText
			resultUnary.operand = LowerExpression(unary.operand)
			Return resultUnary
		End If

		Local binary:TBoundBinaryExpression = TBoundBinaryExpression(bound)
		If binary Then
			If binary.resolvedCall Then Return LowerResolvedOperatorCall(binary.resolvedCall, binary.left, [binary.right], bound)
			If binary.operatorText = "=" Or binary.operatorText = "<>" Then
				Local structOperand:Int = TExpressionBinder.StructNullOperand(binary.left.semanticType, binary.right.semanticType)
				If structOperand >= 0 Then
					Local comparison:TCompilerIrBinary = New TCompilerIrBinary
					InitializeExpression(comparison, IR_EXPRESSION_BINARY, bound)
					comparison.operatorText = "discard-left"
					Local operand:TBoundExpression = binary.left
					If structOperand = 1 Then operand = binary.right
					comparison.left = LowerExpression(operand)
					comparison.right = FusionIntLiteral(binary.operatorText = "<>", comparison.source)
					If Not comparison.left Then Return Null
					Return comparison
				End If
				If TExpressionBinder.SameStructType(binary.left.semanticType, binary.right.semanticType) Then Return LowerStructComparison(binary.operatorText, binary.left, binary.right, bound)
			End If
			If TCallableSemanticType(binary.left.semanticType) Or TCallableSemanticType(binary.right.semanticType) Then
				Local callableOperation:String = binary.operatorText.ToLower()
				If callableOperation = "and" Or callableOperation = "or" Then
					Local callableTruthBinary:TCompilerIrBinary = New TCompilerIrBinary
					InitializeExpression(callableTruthBinary, IR_EXPRESSION_BINARY, bound)
					callableTruthBinary.semanticType = "Int"
					callableTruthBinary.operatorText = binary.operatorText
					callableTruthBinary.left = LowerCondition(binary.left)
					callableTruthBinary.right = LowerCondition(binary.right)
					Return callableTruthBinary
				End If
			End If
			If TClosureSemanticType(binary.left.semanticType) Or TClosureSemanticType(binary.right.semanticType) Then
				Local closureOperation:String = binary.operatorText.ToLower()
				If closureOperation = "and" Or closureOperation = "or" Then
					Local closureTruthBinary:TCompilerIrBinary = New TCompilerIrBinary
					InitializeExpression(closureTruthBinary, IR_EXPRESSION_BINARY, bound)
					closureTruthBinary.semanticType = "Int"
					closureTruthBinary.operatorText = binary.operatorText
					closureTruthBinary.left = LowerCondition(binary.left)
					closureTruthBinary.right = LowerCondition(binary.right)
					Return closureTruthBinary
				End If
				If binary.operatorText = "=" Or binary.operatorText = "<>" Then
					Local closureIdentity:TCompilerIrManagedIdentity = New TCompilerIrManagedIdentity
					InitializeExpression(closureIdentity, IR_EXPRESSION_MANAGED_IDENTITY, bound)
					closureIdentity.operatorText = binary.operatorText
					closureIdentity.managedKind = IR_MANAGED_REFERENCE_CLOSURE
					closureIdentity.left = LowerContextualExpression(binary.left, binary.right.semanticType)
					closureIdentity.right = LowerContextualExpression(binary.right, binary.left.semanticType)
					Return closureIdentity
				End If
				AddUnsupported("BMXC1243", TBccMessages.IrLoweringClosureBinaryOperationUnsupported(binary.operatorText), bound.syntax)
				Return Null
			End If
			If IsObjectReferenceType(binary.left.semanticType) Or IsObjectReferenceType(binary.right.semanticType) Then
				Local objectOperation:String = binary.operatorText.ToLower()
				If objectOperation = "and" Or objectOperation = "or" Then
					Local objectTruthBinary:TCompilerIrBinary = New TCompilerIrBinary
					objectTruthBinary.kind = IR_EXPRESSION_BINARY
					objectTruthBinary.semanticType = "Int"
					objectTruthBinary.source = SourceOf(bound.syntax)
					objectTruthBinary.operatorText = binary.operatorText
					objectTruthBinary.left = LowerCondition(binary.left)
					objectTruthBinary.right = LowerCondition(binary.right)
					Return objectTruthBinary
				End If
				If binary.operatorText = "=" Or binary.operatorText = "<>" Then
					Local objectIdentity:TCompilerIrManagedIdentity = New TCompilerIrManagedIdentity
					InitializeExpression(objectIdentity, IR_EXPRESSION_MANAGED_IDENTITY, bound)
					objectIdentity.operatorText = binary.operatorText
					objectIdentity.managedKind = IR_MANAGED_REFERENCE_OBJECT
					objectIdentity.left = LowerContextualExpression(binary.left, binary.right.semanticType)
					objectIdentity.right = LowerContextualExpression(binary.right, binary.left.semanticType)
					Return objectIdentity
				End If
				AddUnsupported("BMXC1147", TBccMessages.IrLoweringObjectBinaryOperationUnsupported(binary.operatorText), bound.syntax)
				Return Null
			End If
			If IsArrayType(binary.left.semanticType) Or IsArrayType(binary.right.semanticType) Or IsArrayType(bound.semanticType) Then
				Local arrayOperation:String = binary.operatorText.ToLower()
				If arrayOperation = "-" And TConversionClassifier.IsIntegral(bound.semanticType) And (IsPointerType(binary.left.semanticType) Or IsPointerType(binary.right.semanticType)) Then
					Local arrayPointerDifference:TCompilerIrPointerBinary = New TCompilerIrPointerBinary
					InitializeExpression(arrayPointerDifference, IR_EXPRESSION_POINTER_BINARY, bound)
					arrayPointerDifference.operatorText = binary.operatorText
					If IsPointerType(binary.left.semanticType) Then
						arrayPointerDifference.left = LowerExpression(binary.left)
						arrayPointerDifference.right = LowerArrayToPointer(binary.right, binary.left.semanticType)
					Else
						arrayPointerDifference.left = LowerArrayToPointer(binary.left, binary.right.semanticType)
						arrayPointerDifference.right = LowerExpression(binary.right)
					End If
					Return arrayPointerDifference
				End If
				If arrayOperation = "and" Or arrayOperation = "or" Then
					Local arrayTruthBinary:TCompilerIrBinary = New TCompilerIrBinary
					arrayTruthBinary.kind = IR_EXPRESSION_BINARY
					arrayTruthBinary.semanticType = "Int"
					arrayTruthBinary.source = SourceOf(bound.syntax)
					arrayTruthBinary.operatorText = binary.operatorText
					arrayTruthBinary.left = LowerCondition(binary.left)
					arrayTruthBinary.right = LowerCondition(binary.right)
					Return arrayTruthBinary
				End If
				Local arrayType:TArraySemanticType = TArraySemanticType(bound.semanticType)
				If Not arrayType Then arrayType = TArraySemanticType(binary.left.semanticType)
				If binary.operatorText = "+" And arrayType And IsSupportedArrayElementType(arrayType.elementType) Then
					Local concat:TCompilerIrArrayConcat = New TCompilerIrArrayConcat
					InitializeExpression(concat, IR_EXPRESSION_ARRAY_CONCAT, bound)
					concat.elementType = TypeName(arrayType.elementType)
					concat.elementEncoding = ArrayElementEncoding(arrayType.elementType)
					Local concatEnum:TCompilerIrEnum = EnumForType(arrayType.elementType)
					If concatEnum Then concat.enumId = concatEnum.enumId
					Local concatStruct:TCompilerIrStruct = StructForType(arrayType.elementType)
					Local concatImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(arrayType.elementType)
					If concatStruct Then concat.structId = concatStruct.structId
					If concatImportedStruct Then concat.importedStructId = concatImportedStruct.importedStructId
					concat.left = LowerExpression(binary.left)
					concat.right = LowerExpression(binary.right)
					Return SequenceArrayConcat(concat, bound.syntax)
				End If
				If binary.operatorText = "=" Or binary.operatorText = "<>" Then
					Local identity:TCompilerIrManagedIdentity = New TCompilerIrManagedIdentity
					InitializeExpression(identity, IR_EXPRESSION_MANAGED_IDENTITY, bound)
					identity.operatorText = binary.operatorText
					identity.managedKind = IR_MANAGED_REFERENCE_ARRAY
					identity.left = LowerContextualExpression(binary.left, binary.right.semanticType)
					identity.right = LowerContextualExpression(binary.right, binary.left.semanticType)
					Return identity
				End If
				AddUnsupported("BMXC1133", TBccMessages.IrLoweringArrayBinaryOperationUnsupported(binary.operatorText), bound.syntax)
				Return Null
			End If
			If IsStringType(binary.left.semanticType) Or IsStringType(binary.right.semanticType) Or IsStringType(bound.semanticType) Then
				Local stringOperation:String = binary.operatorText.ToLower()
				If stringOperation = "and" Or stringOperation = "or" Then
					Local truthBinary:TCompilerIrBinary = New TCompilerIrBinary
					truthBinary.kind = IR_EXPRESSION_BINARY
					truthBinary.semanticType = "Int"
					truthBinary.source = SourceOf(bound.syntax)
					truthBinary.operatorText = binary.operatorText
					truthBinary.left = LowerCondition(binary.left)
					truthBinary.right = LowerCondition(binary.right)
					Return truthBinary
				End If
				If stringOperation = "+" Then
					Local concat:TCompilerIrStringConcat = New TCompilerIrStringConcat
					InitializeExpression(concat, IR_EXPRESSION_STRING_CONCAT, bound)
					concat.left = LowerStringOperand(binary.left)
					concat.right = LowerStringOperand(binary.right)
					Return SequenceStringConcat(concat, bound.syntax)
				End If
				If IsComparisonOperator(stringOperation) Then
					Local comparison:TCompilerIrStringCompare = New TCompilerIrStringCompare
					InitializeExpression(comparison, IR_EXPRESSION_STRING_COMPARE, bound)
					comparison.operatorText = binary.operatorText
					comparison.left = LowerStringOperand(binary.left)
					comparison.right = LowerStringOperand(binary.right)
					Return comparison
				End If
				AddUnsupported("BMXC1123", TBccMessages.IrLoweringStringBinaryOperationUnsupported(binary.operatorText), bound.syntax)
				Return Null
			End If
			If IsPointerType(binary.left.semanticType) Or IsPointerType(binary.right.semanticType) Or IsPointerType(bound.semanticType) Then
				Local pointerOperation:String = binary.operatorText.ToLower()
				If pointerOperation = "and" Or pointerOperation = "or" Then
					Local pointerTruthBinary:TCompilerIrBinary = New TCompilerIrBinary
					pointerTruthBinary.kind = IR_EXPRESSION_BINARY
					pointerTruthBinary.semanticType = "Int"
					pointerTruthBinary.source = SourceOf(bound.syntax)
					pointerTruthBinary.operatorText = binary.operatorText
					pointerTruthBinary.left = LowerCondition(binary.left)
					pointerTruthBinary.right = LowerCondition(binary.right)
					Return pointerTruthBinary
				End If
				If pointerOperation <> "+" And pointerOperation <> "-" And Not IsComparisonOperator(pointerOperation) Then
					AddUnsupported("BMXC1120", TBccMessages.IrLoweringPointerBinaryOperationUnsupported(binary.operatorText), bound.syntax)
					Return Null
				End If
				Local pointerBinary:TCompilerIrPointerBinary = New TCompilerIrPointerBinary
				InitializeExpression(pointerBinary, IR_EXPRESSION_POINTER_BINARY, bound)
				pointerBinary.operatorText = binary.operatorText
				If pointerOperation = "-" And TConversionClassifier.IsIntegral(bound.semanticType) Then
					If IsPointerType(binary.left.semanticType) Then
						pointerBinary.left = LowerExpression(binary.left)
						pointerBinary.right = LowerContextualExpression(binary.right, binary.left.semanticType)
					Else
						pointerBinary.left = LowerContextualExpression(binary.left, binary.right.semanticType)
						pointerBinary.right = LowerExpression(binary.right)
					End If
				Else
					pointerBinary.left = LowerContextualExpression(binary.left, binary.right.semanticType)
					pointerBinary.right = LowerContextualExpression(binary.right, binary.left.semanticType)
				End If
				Return pointerBinary
			End If
			Local resultBinary:TCompilerIrBinary = New TCompilerIrBinary
			InitializeExpression(resultBinary, IR_EXPRESSION_BINARY, bound)
			resultBinary.operatorText = binary.operatorText
			resultBinary.left = LowerContextualExpression(binary.left, binary.right.semanticType)
			resultBinary.right = LowerContextualExpression(binary.right, binary.left.semanticType)
			Return resultBinary
		End If

		Local conversion:TBoundConversionExpression = TBoundConversionExpression(bound)
		If conversion Then
			If conversion.conversionKind = CONVERSION_DEFAULT_VALUE Then
				If TClosureSemanticType(bound.semanticType) Then Return ManagedDefault(TypeName(bound.semanticType), IR_MANAGED_REFERENCE_CLOSURE, SourceOf(bound.syntax))
				If IsStringType(bound.semanticType) Then Return ManagedDefault(TypeName(bound.semanticType), IR_MANAGED_REFERENCE_STRING, SourceOf(bound.syntax))
				If IsArrayType(bound.semanticType) Then Return ManagedDefault(TypeName(bound.semanticType), IR_MANAGED_REFERENCE_ARRAY, SourceOf(bound.syntax))
				If IsExternInterfaceType(bound.semanticType) Then Return ScalarDefault(TypeName(bound.semanticType), SourceOf(bound.syntax))
				If IsObjectReferenceType(bound.semanticType) Then Return ManagedDefault(TypeName(bound.semanticType), IR_MANAGED_REFERENCE_OBJECT, SourceOf(bound.syntax))
				If StructForType(bound.semanticType) Or ImportedStructForType(bound.semanticType) Then Return StructDefault(bound.semanticType, SourceOf(bound.syntax), bound.syntax)
				If IsPointerType(bound.semanticType) Then Return ScalarDefault(TypeName(bound.semanticType), SourceOf(bound.syntax))
				If IsNumericType(bound.semanticType) Or EnumForType(bound.semanticType) Then Return ScalarDefault(TypeName(bound.semanticType), SourceOf(bound.syntax))
				AddUnsupported("BMXC1216", TBccMessages.IrLoweringNullDefaultConversionUnsupported(TypeName(bound.semanticType)), bound.syntax)
				Return Null
			End If
			If conversion.conversionKind = CONVERSION_ENUM_TO_STRING Then
				Local stringEnum:TCompilerIrEnum = EnumForType(conversion.operand.semanticType)
				If Not stringEnum Then
					AddUnsupported("BMXC1103", TBccMessages.IrLoweringEnumToStringRequiresDescriptor(), bound.syntax)
					Return Null
				End If
				Local enumToString:TCompilerIrEnumIntrinsic = New TCompilerIrEnumIntrinsic
				InitializeExpression(enumToString, IR_EXPRESSION_ENUM_INTRINSIC, bound)
				enumToString.intrinsicKind = IR_ENUM_INTRINSIC_TO_STRING
				enumToString.enumId = stringEnum.enumId
				enumToString.receiver = LowerExpression(conversion.operand)
				Return enumToString
			End If
			' BlitzMax String values use the canonical empty String for Null.
			' An explicit String(Object) cast therefore needs the runtime
			' downcast helper rather than a raw C pointer cast: the latter leaks
			' bbNullObject into BBSTRING and makes an absent reflected metadata
			' value truthy.
			If IsStringType(bound.semanticType) And IsObjectReferenceType(conversion.operand.semanticType) Then
				Local objectStringCast:TCompilerIrObjectStringCast = New TCompilerIrObjectStringCast
				InitializeExpression(objectStringCast, IR_EXPRESSION_OBJECT_STRING_CAST, bound)
				objectStringCast.operand = LowerExpression(conversion.operand)
				Return objectStringCast
			End If
			Local targetInterface:TCompilerIrInterface = InterfaceForType(bound.semanticType)
			If targetInterface And Not targetInterface.isExternInterface Then
				Local interfaceCast:TCompilerIrInterfaceCast = New TCompilerIrInterfaceCast
				InitializeExpression(interfaceCast, IR_EXPRESSION_INTERFACE_CAST, bound)
				interfaceCast.interfaceId = targetInterface.interfaceId
				interfaceCast.operand = LowerExpression(conversion.operand)
				Return interfaceCast
			End If
			Local targetClass:TCompilerIrClass = ClassForType(bound.semanticType)
			If targetClass And Not conversion.implicitConversion Then
				Local objectCast:TCompilerIrObjectCast = New TCompilerIrObjectCast
				InitializeExpression(objectCast, IR_EXPRESSION_OBJECT_CAST, bound)
				objectCast.classId = targetClass.classId
				objectCast.operand = LowerExpression(conversion.operand)
				Return objectCast
			End If
			Local targetImportedClass:TCompilerIrImportedClass = ImportedClassForType(bound.semanticType)
			If targetImportedClass And Not conversion.implicitConversion Then
				Local objectCast:TCompilerIrObjectCast = New TCompilerIrObjectCast
				InitializeExpression(objectCast, IR_EXPRESSION_OBJECT_CAST, bound)
				objectCast.importedClassId = targetImportedClass.importedClassId
				objectCast.operand = LowerExpression(conversion.operand)
				Return objectCast
			End If
			Local resultConversion:TCompilerIrConversion = New TCompilerIrConversion
			InitializeExpression(resultConversion, IR_EXPRESSION_CONVERSION, bound)
			resultConversion.conversionKind = conversion.conversionKind
			resultConversion.implicitConversion = conversion.implicitConversion
			Local conversionArray:TArraySemanticType = TArraySemanticType(bound.semanticType)
			If conversionArray And Not conversion.implicitConversion Then
				resultConversion.arrayCastElementEncoding = ArrayElementEncoding(conversionArray.elementType)
			End If
			If conversion.conversionKind = CONVERSION_ARRAY_TO_POINTER And TArraySemanticType(conversion.operand.semanticType) Then
				resultConversion.arrayToPointerUsesHeapStorage = True
			End If
			Local conversionCallable:TCallableSemanticType = TCallableSemanticType(bound.semanticType)
			If conversionCallable Then
				resultConversion.callableReturnType = TypeName(conversionCallable.returnType)
				resultConversion.callableParameters = CallableParameters(conversionCallable)
				resultConversion.callableCallingConvention = conversionCallable.callingConvention
			End If
			If Not conversion.implicitConversion And TConversionClassifier.IsIntegral(conversion.operand.semanticType) Then
				Local conversionEnum:TCompilerIrEnum = EnumForType(bound.semanticType)
				If conversionEnum Then resultConversion.checkedEnumId = conversionEnum.enumId
			End If
			resultConversion.operand = LowerExpression(conversion.operand)
			Return resultConversion
		End If

		Local creation:TBoundNewExpression = TBoundNewExpression(bound)
		If creation And Not IsArrayType(bound.semanticType) And ImportedStructForType(creation.createdType) Then
			Local importedStruct:TCompilerIrImportedStruct = ImportedStructForType(creation.createdType)
			Local importedConstructor:TCompilerIrImportedStructRoutine
			Local genericImportedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(genericStructsByTypeName.ValueForKey(TypeName(creation.createdType).ToLower()))
			If genericImportedStruct Then
				For Local candidate:TCompilerIrImportedStructRoutine = EachIn importedStruct.routines
					If GenericStructConstructorMatches(candidate, creation) Then importedConstructor = candidate; Exit
				Next
			Else If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
				importedConstructor = ImportedStructRoutine(creation.resolvedConstructor.routine, bound.syntax)
			End If
			Local importedStructNew:TCompilerIrStructNew = New TCompilerIrStructNew
			InitializeExpression(importedStructNew, IR_EXPRESSION_STRUCT_NEW, bound)
			importedStructNew.importedStructId = importedStruct.importedStructId
			If importedConstructor And importedConstructor.isConstructor Then
				importedStructNew.importedConstructorId = importedConstructor.routineId
			Else If creation.arguments.length Then
				AddUnsupported("BMXC1196", TBccMessages.IrLoweringImportedStructConstructionRequiresConstructorHelper(), bound.syntax)
				Return Null
			End If
			If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
				Local importedArgumentsSucceeded:Int
				importedStructNew.arguments = LowerResolvedArguments(creation.arguments, creation.resolvedConstructor.routine, bound.syntax, importedArgumentsSucceeded, creation.resolvedConstructor)
				If Not importedArgumentsSucceeded Then Return Null
			End If
			If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
				Return SequenceResolvedArguments(importedStructNew, importedStructNew.arguments, creation.resolvedConstructor.routine, bound.syntax)
			End If
			Return importedStructNew
		End If
		If creation And Not IsArrayType(bound.semanticType) And StructForType(creation.createdType) Then
			Local irStruct:TCompilerIrStruct = StructForType(creation.createdType)
			Local constructor:TCompilerIrFunction
			If creation.resolvedConstructor And creation.resolvedConstructor.routine Then constructor = TCompilerIrFunction(functionsBySymbol.ValueForKey(creation.resolvedConstructor.routine))
			If creation.arguments.length And Not constructor Then
				AddUnsupported("BMXC1196", TBccMessages.IrLoweringStructConstructionRequiresLoweredConstructor(), bound.syntax)
				Return Null
			End If
			Local structNew:TCompilerIrStructNew = New TCompilerIrStructNew
			InitializeExpression(structNew, IR_EXPRESSION_STRUCT_NEW, bound)
			structNew.structId = irStruct.structId
			If constructor Then structNew.constructorFunctionId = constructor.functionId
			If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
				Local argumentsSucceeded:Int
				structNew.arguments = LowerResolvedArguments(creation.arguments, creation.resolvedConstructor.routine, bound.syntax, argumentsSucceeded, creation.resolvedConstructor)
				If Not argumentsSucceeded Then Return Null
			End If
			If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
				Return SequenceResolvedArguments(structNew, structNew.arguments, creation.resolvedConstructor.routine, bound.syntax)
			End If
			Return structNew
		End If
		If creation And Not IsArrayType(bound.semanticType) And IsObjectReferenceType(creation.createdType) Then
			Local importedClass:TCompilerIrImportedClass = ImportedClassForType(creation.createdType)
			If importedClass Then
				Local selectedConstructor:TCompilerIrImportedConstructor
				If importedClass.isGenericSpecialization Then
					If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
						For Local candidate:TCompilerIrImportedConstructor = EachIn importedClass.constructors
							If GenericTypeConstructorMatches(candidate, creation) Then selectedConstructor = candidate; Exit
						Next
					Else If Not creation.arguments.length Then
						' An inherited constructor with optional parameters does not
						' replace BlitzMax's implicit derived New().
						selectedConstructor = ImplicitImportedConstructor(importedClass, bound.syntax)
					End If
				Else If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
				selectedConstructor = ImportedConstructorForClass(importedClass, creation.resolvedConstructor.routine, creation.resolvedConstructor.parameterTypes, bound.syntax)
				Else If Not creation.arguments.length Then
					selectedConstructor = ImplicitImportedConstructor(importedClass, bound.syntax)
				End If
				If Not selectedConstructor Then
					AddUnsupported("BMXC1171", TBccMessages.IrLoweringImportedTypeAllocationRequiresConstructorAbi(), bound.syntax)
					Return Null
				End If
				Local importedObjectNew:TCompilerIrObjectNew = New TCompilerIrObjectNew
				InitializeExpression(importedObjectNew, IR_EXPRESSION_OBJECT_NEW, bound)
				importedObjectNew.importedClassId = importedClass.importedClassId
				If creation.instanceExpression Then importedObjectNew.dynamicClassSource = LowerExpression(creation.instanceExpression)
				importedObjectNew.importedConstructorId = selectedConstructor.constructorId
				If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
					Local argumentsSucceeded:Int
					importedObjectNew.arguments = LowerResolvedArguments(creation.arguments, creation.resolvedConstructor.routine, bound.syntax, argumentsSucceeded, creation.resolvedConstructor)
					If Not argumentsSucceeded Then Return Null
					NormalizeGenericManagedConstructorDefaults(importedObjectNew.arguments, selectedConstructor.parameters)
				Else
					importedObjectNew.arguments = New TCompilerIrExpression[0]
				End If
				If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
					Return SequenceResolvedArguments(importedObjectNew, importedObjectNew.arguments, creation.resolvedConstructor.routine, bound.syntax)
				End If
				Return importedObjectNew
			End If
			Local irClass:TCompilerIrClass = ClassForType(creation.createdType)
			Local constructor:TCompilerIrFunction
			If creation.resolvedConstructor And creation.resolvedConstructor.routine Then constructor = TCompilerIrFunction(functionsBySymbol.ValueForKey(creation.resolvedConstructor.routine))
			If irClass And creation.resolvedConstructor And creation.resolvedConstructor.routine And (Not constructor Or constructor.ownerClassId <> irClass.classId) Then
				constructor = InheritedConstructor(irClass, creation.resolvedConstructor.routine, creation.resolvedConstructor.parameterTypes, bound.syntax)
			End If
			If irClass And (Not creation.arguments.length Or constructor) Then
				Local objectNew:TCompilerIrObjectNew = New TCompilerIrObjectNew
				InitializeExpression(objectNew, IR_EXPRESSION_OBJECT_NEW, bound)
				objectNew.classId = irClass.classId
				If creation.instanceExpression Then objectNew.dynamicClassSource = LowerExpression(creation.instanceExpression)
				If constructor And creation.resolvedConstructor.routine.parameters.length Then objectNew.constructorFunctionId = constructor.functionId
				If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
					Local argumentsSucceeded:Int
					objectNew.arguments = LowerResolvedArguments(creation.arguments, creation.resolvedConstructor.routine, bound.syntax, argumentsSucceeded, creation.resolvedConstructor)
					If Not argumentsSucceeded Then Return Null
				Else
					objectNew.arguments = New TCompilerIrExpression[0]
				End If
				If creation.resolvedConstructor And creation.resolvedConstructor.routine Then
					Return SequenceResolvedArguments(objectNew, objectNew.arguments, creation.resolvedConstructor.routine, bound.syntax)
				End If
				Return objectNew
			End If
			If creation.instanceExpression And Not creation.arguments.length Then
				' The root Object type has no ordinary source/imported class record,
				' but production's deprecated `New value` form allocates through the
				' runtime class carried by that value.
				Local dynamicObjectNew:TCompilerIrObjectNew = New TCompilerIrObjectNew
				InitializeExpression(dynamicObjectNew, IR_EXPRESSION_OBJECT_NEW, bound)
				dynamicObjectNew.dynamicClassSource = LowerExpression(creation.instanceExpression)
				Return dynamicObjectNew
			End If
			AddUnsupported("BMXC1148", TBccMessages.IrLoweringObjectAllocationRequiresConstructor(), bound.syntax)
			Return Null
		End If
		If creation And IsArrayType(bound.semanticType) Then
			Local createdArray:TArraySemanticType = TArraySemanticType(bound.semanticType)
			If Not createdArray Or createdArray.rank <= 0 Or creation.dimensions.length <> createdArray.rank Then
				AddUnsupported("BMXC1134", TBccMessages.IrLoweringHeapArrayAllocationDimensionMismatch(), bound.syntax)
				Return Null
			End If
			If Not IsSupportedArrayElementType(createdArray.elementType) Then
				AddUnsupported("BMXC1132", TBccMessages.IrLoweringArrayElementTypeUnsupported(TypeName(createdArray.elementType)), bound.syntax)
				Return Null
			End If
			Local arrayNew:TCompilerIrArrayNew = New TCompilerIrArrayNew
			InitializeExpression(arrayNew, IR_EXPRESSION_ARRAY_NEW, bound)
			arrayNew.elementType = TypeName(createdArray.elementType)
			arrayNew.elementEncoding = ArrayElementEncoding(createdArray.elementType)
			Local arrayEnum:TCompilerIrEnum = EnumForType(createdArray.elementType)
			If arrayEnum Then arrayNew.enumId = arrayEnum.enumId
			Local arrayStruct:TCompilerIrStruct = StructForType(createdArray.elementType)
			Local arrayImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(createdArray.elementType)
			If arrayStruct Then
				arrayNew.structId = arrayStruct.structId
				arrayStruct.arrayInitializerRequired = True
			End If
			If arrayImportedStruct Then
				arrayNew.importedStructId = arrayImportedStruct.importedStructId
			End If
			arrayNew.rank = createdArray.rank
			arrayNew.dimensions = New TCompilerIrExpression[creation.dimensions.length]
			For Local dimensionIndex:Int = 0 Until creation.dimensions.length
				arrayNew.dimensions[dimensionIndex] = LowerExpression(creation.dimensions[dimensionIndex])
				If Not arrayNew.dimensions[dimensionIndex] Then Return Null
			Next
			Return arrayNew
		End If

		Local passthrough:TBoundPassthroughExpression = TBoundPassthroughExpression(bound)
		If passthrough Then Return LowerExpression(passthrough.operand)
		If creation And MissingExecutableGenericSpecialization(creation.createdType) Then Return Null

		AddUnsupported("BMXC1015", TBccMessages.IrLoweringBoundExpressionKindUnsupported(bound.boundKind), bound.syntax)
		Return Null
	End Method

	Method LowerRangeIndexSlice:TCompilerIrExpression(indexed:TBoundIndexExpression, bound:TBoundExpression)
		If Not indexed Or indexed.indexes.length <> 1 Or Not indexed.access Then Return Null
		Local rangeType:TSemanticType = indexed.indexes[0].semanticType
		Local rangeStruct:TCompilerIrImportedStruct = ImportedStructForType(rangeType)
		If Not rangeStruct Then
			AddUnsupported("BMXC1211", TBccMessages.IrLoweringRangeStructAbiMissing(), bound.syntax)
			Return Null
		End If
		Local startRoutine:TCompilerIrImportedStructRoutine = GenericImportedStructRoutine(rangeStruct, indexed.access.rangeStartRoutine)
		Local endRoutine:TCompilerIrImportedStructRoutine = GenericImportedStructRoutine(rangeStruct, indexed.access.rangeEndRoutine)
		If Not startRoutine Or Not endRoutine Then
			AddUnsupported("BMXC1211", TBccMessages.IrLoweringRangeBoundResolutionAbiMissing(), bound.syntax)
			Return Null
		End If

		Local loweredReceiver:TCompilerIrExpression = LowerExpression(indexed.receiver)
		Local loweredRange:TCompilerIrExpression = LowerExpression(indexed.indexes[0])
		If Not loweredReceiver Or Not loweredRange Then Return Null
		Local receiverMaterialization:TCompilerIrMaterialize = BeginMaterialization(loweredReceiver, indexed.receiver.syntax)
		Local rangeMaterialization:TCompilerIrMaterialize = BeginMaterialization(loweredRange, indexed.indexes[0].syntax)
		Local receiverReference:TCompilerIrSymbolReference = TemporaryReference(receiverMaterialization, indexed.receiver, indexed.receiver.syntax, "range_receiver")

		Local length:TCompilerIrExpression
		If indexed.access.accessKind = INDEX_ACCESS_RANGE_STRING Then
			Local stringLength:TCompilerIrStringLength = New TCompilerIrStringLength
			stringLength.kind = IR_EXPRESSION_STRING_LENGTH
			stringLength.semanticType = "Int"
			stringLength.source = SourceOf(bound.syntax)
			stringLength.receiver = receiverReference
			length = stringLength
		Else
			Local arrayLength:TCompilerIrArrayLength = New TCompilerIrArrayLength
			arrayLength.kind = IR_EXPRESSION_ARRAY_LENGTH
			arrayLength.semanticType = "Int"
			arrayLength.source = SourceOf(bound.syntax)
			arrayLength.receiver = receiverReference
			length = arrayLength
		End If

		Local lowerBound:TCompilerIrCall = RangeBoundCall(startRoutine, rangeMaterialization, indexed.indexes[0], length, bound.syntax)
		Local upperBound:TCompilerIrCall = RangeBoundCall(endRoutine, rangeMaterialization, indexed.indexes[0], length, bound.syntax)
		Local sliceExpression:TCompilerIrExpression
		If indexed.access.accessKind = INDEX_ACCESS_RANGE_STRING Then
			Local stringSlice:TCompilerIrStringSlice = New TCompilerIrStringSlice
			InitializeExpression(stringSlice, IR_EXPRESSION_STRING_SLICE, bound)
			stringSlice.receiver = receiverReference
			stringSlice.lowerBound = lowerBound
			stringSlice.upperBound = upperBound
			sliceExpression = stringSlice
		Else
			Local arrayType:TArraySemanticType = TArraySemanticType(indexed.receiver.semanticType)
			If Not arrayType Or arrayType.rank <> 1 Or Not IsSupportedArrayElementType(arrayType.elementType) Then
				AddUnsupported("BMXC1210", TBccMessages.IrLoweringRangeSlicingReceiverUnsupported(), bound.syntax)
				Return Null
			End If
			Local arraySlice:TCompilerIrArraySlice = New TCompilerIrArraySlice
			InitializeExpression(arraySlice, IR_EXPRESSION_ARRAY_SLICE, bound)
			arraySlice.receiver = receiverReference
			arraySlice.lowerBound = lowerBound
			arraySlice.upperBound = upperBound
			arraySlice.elementType = TypeName(arrayType.elementType)
			arraySlice.elementEncoding = ArrayElementEncoding(arrayType.elementType)
			Local elementStruct:TCompilerIrStruct = StructForType(arrayType.elementType)
			Local elementImportedStruct:TCompilerIrImportedStruct = ImportedStructForType(arrayType.elementType)
			If elementStruct Then
				arraySlice.structId = elementStruct.structId
				elementStruct.arrayInitializerRequired = True
			End If
			If elementImportedStruct Then arraySlice.importedStructId = elementImportedStruct.importedStructId
			sliceExpression = arraySlice
		End If
		rangeMaterialization.expression = sliceExpression
		rangeMaterialization.semanticType = TypeName(bound.semanticType)
		receiverMaterialization.expression = rangeMaterialization
		receiverMaterialization.semanticType = TypeName(bound.semanticType)
		Return receiverMaterialization
	End Method

	Method RangeBoundCall:TCompilerIrCall(routine:TCompilerIrImportedStructRoutine, materialization:TCompilerIrMaterialize, boundRange:TBoundExpression, length:TCompilerIrExpression, syntax:TSyntaxNode)
		Local call:TCompilerIrCall = New TCompilerIrCall
		call.kind = IR_EXPRESSION_CALL
		call.semanticType = "Int"
		call.source = SourceOf(syntax)
		call.functionId = routine.routineId
		call.functionName = routine.name
		call.isExternal = True
		call.dispatchKind = IR_CALL_DISPATCH_STRUCT
		Local address:TCompilerIrAddressOf = New TCompilerIrAddressOf
		address.kind = IR_EXPRESSION_ADDRESS_OF
		address.semanticType = materialization.temporaryType
		address.source = SourceOf(syntax)
		address.operand = TemporaryReference(materialization, boundRange, syntax, "range")
		call.receiver = address
		If routine.parameters.length Then call.arguments = [length]
		Return call
	End Method

	Method LowerGenericStaticGlobal:TCompilerIrExpression(access:TResolvedMemberAccess, bound:TBoundExpression)
		If Not access Or Not access.member Or access.member.kind <> SYMBOL_GLOBAL Or Not access.member.containingScope Or Not access.member.containingScope.owner Then Return Null
		Local owner:TSymbol = access.member.containingScope.owner
		If (owner.kind <> SYMBOL_TYPE And owner.kind <> SYMBOL_STRUCT) Or owner.genericArity <= 0 Then Return Null
		Local externalGlobal:TCompilerIrExternalGlobal
		If access.lookupType Then externalGlobal = TCompilerIrExternalGlobal(genericStaticGlobalsByKey.ValueForKey(GenericStaticGlobalKey(TypeName(access.lookupType), access.member.name)))
		If Not externalGlobal And access.receiverType Then externalGlobal = TCompilerIrExternalGlobal(genericStaticGlobalsByKey.ValueForKey(GenericStaticGlobalKey(TypeName(access.receiverType), access.member.name)))
		If Not externalGlobal Then
			AddUnsupported("BMXC1230", TBccMessages.IrLoweringGenericStaticMemberSpecializationOwnerMissing(access.member.QualifiedName()), bound.syntax)
			Return Null
		End If
		Local resultSymbol:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
		InitializeExpression(resultSymbol, IR_EXPRESSION_SYMBOL, bound)
		resultSymbol.symbolId = externalGlobal.symbolId
		resultSymbol.name = access.member.name
		resultSymbol.isExternal = True
		Return resultSymbol
	End Method

	Method LowerResolvedOperatorCall:TCompilerIrExpression(resolved:TResolvedCall, receiver:TBoundExpression, arguments:TBoundExpression[], source:TBoundExpression)
		If Not resolved Or Not resolved.routine Or Not receiver Then Return Null
		Local call:TBoundCallExpression = New TBoundCallExpression
		call.boundKind = BOUND_EXPRESSION_CALL
		call.syntax = source.syntax
		call.semanticType = source.semanticType
		call.resolvedCall = resolved
		call.receiver = receiver
		call.arguments = arguments
		Return LowerExpression(call)
	End Method

	Method LowerObjectAssignmentInitialization:TCompilerIrStatement(assignment:TBoundAssignmentStatement, target:TBoundExpression)
		Local named:TNamedSemanticType = TNamedSemanticType(target.semanticType)
		If Not named Or Not named.symbol Or named.symbol.kind <> SYMBOL_TYPE Or analysis.model.IsAbstractType(named.symbol) Then Return Null
		If Not ClassForType(target.semanticType) And Not ImportedClassForType(target.semanticType) Then Return Null
		If TBoundSelfExpression(target) Then Return Null

		Local loweredTarget:TCompilerIrExpression = LowerAddressableExpression(target)
		Local storage:TCompilerIrExpression = loweredTarget
		Local addressPrefix:TCompilerIrMaterialize[]
		While TCompilerIrMaterialize(storage)
			Local materialization:TCompilerIrMaterialize = TCompilerIrMaterialize(storage)
			addressPrefix :+ [materialization]
			storage = materialization.expression
		Wend
		If Not IsAddressableExpression(storage) And Not TCompilerIrPointerElement(storage) Then Return Null
		Local source:TCompilerSourceLocation = SourceOf(assignment.syntax)
		Local address:TCompilerIrAddressOf = New TCompilerIrAddressOf
		address.kind = IR_EXPRESSION_ADDRESS_OF
		address.semanticType = storage.semanticType + " Ptr"
		address.source = source
		address.operand = storage
		If addressPrefix.length Then
			' A comma expression yields a value in C. Take the address of
			' the actual lvalue inside any receiver/index materializations.
			addressPrefix[addressPrefix.length - 1].expression = address
			For Local materialization:TCompilerIrMaterialize = EachIn addressPrefix
				materialization.semanticType = address.semanticType
			Next
		Else
			loweredTarget = address
		End If
		Local slot:TCompilerIrSymbolReference = FusionSymbol("assignment_slot_" + NewTemporaryId(), "assignment_slot", address.semanticType, source)

		' Hold the storage address across construction and dispatch so a field
		' receiver or array index with side effects is evaluated only once.
		Local receiver:TCompilerIrPointerElement = New TCompilerIrPointerElement
		receiver.kind = IR_EXPRESSION_POINTER_ELEMENT
		receiver.semanticType = storage.semanticType
		receiver.elementType = storage.semanticType
		receiver.source = source
		receiver.receiver = slot
		receiver.index = FusionIntLiteral(0, source)

		Local missing:TCompilerIrManagedTruth = New TCompilerIrManagedTruth
		missing.kind = IR_EXPRESSION_MANAGED_TRUTH
		missing.semanticType = "Int"
		missing.source = source
		missing.operand = receiver
		missing.managedKind = IR_MANAGED_REFERENCE_OBJECT
		missing.negate = True

		Local creation:TBoundNewExpression = New TBoundNewExpression
		creation.boundKind = BOUND_EXPRESSION_NEW
		creation.syntax = target.syntax
		creation.semanticType = target.semanticType
		creation.createdType = target.semanticType
		Local newObject:TCompilerIrExpression = LowerExpression(creation)
		If Not newObject Then Return Null
		Local initialize:TCompilerIrIf = FusionIf(missing, [FusionAssignment(receiver, "=", newObject, source)], Null, source)

		Local oldOverride:Object = expressionOverrides.ValueForKey(target)
		expressionOverrides.Insert(target, receiver)
		Local invoke:TCompilerIrExpression = LowerResolvedOperatorCall(assignment.resolvedCall, target, [assignment.value], target)
		If oldOverride Then expressionOverrides.Insert(target, oldOverride) Else expressionOverrides.Remove(target)
		If Not invoke Then Return Null

		' Legacy's assignment helper receives the evaluated right-hand side
		' before it checks or initializes the destination.
		Local operation:TCompilerIrExpression = invoke
		While TCompilerIrMaterialize(operation)
			operation = TCompilerIrMaterialize(operation).expression
		Wend
		Local call:TCompilerIrCall = TCompilerIrCall(operation)
		If call And call.arguments.length = 1 Then
			Local argument:TCompilerIrExpression = call.arguments[0]
			Local callable:TCallableSemanticType = TCallableSemanticType(assignment.resolvedCall.routine.parameters[0].semanticType)
			Local addressArgument:Int = MaterializedAddressExpression(argument) <> Null
			If Not (callable And addressArgument) Then
				Local value:TCompilerIrMaterialize = BeginMaterialization(argument, assignment.syntax)
				value.temporaryIsAddress = addressArgument
				If callable Then
					value.temporaryCallableReturnType = TypeName(callable.returnType)
					value.temporaryCallableParameters = CallableParameters(callable)
					value.temporaryCallableCallingConvention = callable.callingConvention
				End If
				call.arguments[0] = TemporaryReference(value, Null, assignment.syntax, "assignment_value")
				value.expression = missing
				value.semanticType = missing.semanticType
				initialize.condition = value
			End If
		End If
		Local declaration:TCompilerIrStatement = FusionVariable(slot, loweredTarget, source)
		Return FusionIf(FusionIntLiteral(1, source), [declaration, initialize, FusionExpressionStatement(invoke, source)], Null, source)
	End Method

	Method PublishInheritedConstructorHelpers()
		Local binder:TExpressionBinder = TExpressionBinder.Create(analysis.model)
		For Local symbol:TSymbol = EachIn classSymbols
			Local owner:TCompilerIrClass = TCompilerIrClass(classesBySymbol.ValueForKey(symbol))
			If Not owner Or Not (owner.isPublished Or owner.hasStableLocalAbi) Or Not (owner.baseClassId.length Or owner.baseImportedClassId.length) Then Continue
			For Local constructor:TSymbol = EachIn binder.RoutineMemberSymbols(symbol.declaredType, "New")
				If Not constructor.parameters.length Or constructor.genericArity Or Not constructor.containingScope Then Continue
				Local declaringType:TSymbol = constructor.containingScope.owner
				If Not declaringType Or declaringType = symbol Then Continue
				If Not binder.ConstructorAccessible(constructor, declaringType, symbol.memberScope) Then Continue
				Local declaringReceiver:TSemanticType = binder.MemberDeclaringType(symbol.declaredType, constructor)
				Local namedDeclaringReceiver:TNamedSemanticType = TNamedSemanticType(declaringReceiver)
				If constructor.isImported And (Not namedDeclaringReceiver Or Not namedDeclaringReceiver.typeArguments.length) And Not ImportedConstructorParametersSupported(constructor) Then Continue
				Local parameterTypes:TSemanticType[] = binder.SubstituteTypes(constructor.parameterTypes, TExpressionBinder.TypeSubstitutions(declaringReceiver))
				InheritedConstructor(owner, constructor, parameterTypes, symbol.declaration)
			Next
		Next
	End Method

	Method InheritedConstructor:TCompilerIrFunction(owner:TCompilerIrClass, symbol:TSymbol, parameterTypes:TSemanticType[], useSyntax:TSyntaxNode)
		If Not owner Or Not symbol Or symbol.kind <> SYMBOL_ROUTINE Or symbol.name.ToLower() <> "new" Then Return Null
		Local constructors:TMap = TMap(inheritedConstructorsByClass.ValueForKey(owner))
		If Not constructors Then
			constructors = New TMap
			inheritedConstructorsByClass.Insert(owner, constructors)
		End If
		Local known:TCompilerIrFunction = TCompilerIrFunction(constructors.ValueForKey(symbol))
		If known Then Return known
		Local chained:TCompilerIrFunction
		Local chainedImported:TCompilerIrImportedConstructor
		' An inherited constructor may be declared more than one level above the
		' allocated Type.  Preserve an initializer layer for every intervening
		' source Type instead of chaining the most-derived wrapper straight to the
		' declaring ancestor and leaving the intermediate fields uninitialized.
		If owner.baseClassId.length Then
			chained = TCompilerIrFunction(functionsBySymbol.ValueForKey(symbol))
			If Not chained Or chained.ownerClassId <> owner.baseClassId Then
				Local baseOwner:TCompilerIrClass = ClassById(owner.baseClassId)
				chained = InheritedConstructor(baseOwner, symbol, parameterTypes, useSyntax)
			End If
		Else If owner.baseImportedClassId.length Then
			chainedImported = ImportedConstructorForClass(ImportedClassById(owner.baseImportedClassId), symbol, parameterTypes, useSyntax)
		End If
		If Not chained And Not chainedImported Then Return Null
		Local routine:TCompilerIrFunction = New TCompilerIrFunction
		routine.functionId = "fn" + nextFunctionId
		nextFunctionId :+ 1
		routine.name = "New"
		' Inherited constructors are synthesized after the ordinary routine-shell
		' pass, so they do not pass through the normal ABI-name assignment.  A
		' bare function-id fallback is only unique inside one generated C unit and
		' can collide with an application's routines when a module header is
		' included.  Keep application-local spelling unchanged, but give module
		' forwarders an owner-qualified public identity when they cross the module
		' boundary and a module-qualified private identity otherwise.
		If owner.isPublished Or owner.hasStableLocalAbi Then
			routine.abiName = TCompilerAbiNamer.InheritedConstructorName(owner.abiName, symbol)
			routine.implementationAbiName = routine.abiName
		Else If analysis And analysis.model And analysis.model.moduleName.length Then
			routine.abiName = TCompilerAbiNamer.PrivateRoutineName(analysis.model, symbol, routine.functionId)
		End If
		routine.returnType = "Void"
		routine.source = SourceOf(useSyntax)
		routine.isMethod = True
		routine.lifecycleKind = IR_LIFECYCLE_CONSTRUCTOR
		routine.isInheritedConstructor = True
		routine.constructorChainKind = IR_CONSTRUCTOR_CHAIN_BASE
		routine.ownerClassId = owner.classId
		routine.receiver = New TCompilerIrParameter
		routine.receiver.symbolId = "self"
		routine.receiver.name = "self"
		routine.receiver.semanticType = owner.semanticType
		routine.parameters = New TCompilerIrParameter[symbol.parameters.length]
		routine.chainedConstructorArguments = New TCompilerIrExpression[symbol.parameters.length]
		For Local index:Int = 0 Until symbol.parameters.length
			Local sourceParameter:TSemanticParameter = symbol.parameters[index]
			Local parameter:TCompilerIrParameter = New TCompilerIrParameter
			parameter.symbolId = "p" + index
			If sourceParameter And sourceParameter.symbol Then parameter.name = sourceParameter.symbol.name Else parameter.name = "arg" + index
			If sourceParameter Then
				parameter.semanticType = TypeName(parameterTypes[index])
				parameter.passingMode = sourceParameter.passingMode
				parameter.isOptional = sourceParameter.optional
				PopulateParameterShape(parameter, parameterTypes[index])
			End If
			routine.parameters[index] = parameter
			Local argument:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
			argument.kind = IR_EXPRESSION_SYMBOL
			argument.semanticType = parameter.semanticType
			argument.source = routine.source
			argument.symbolId = parameter.symbolId
			argument.name = parameter.name
			' A Var parameter already holds its caller's address. Forward the
			' parameter itself, as opposed to reading through that address.
			routine.chainedConstructorArguments[index] = argument
		Next
		If chained Then routine.chainedConstructorFunctionId = chained.functionId
		If chainedImported Then routine.chainedImportedConstructorId = chainedImported.constructorId
		routine.body = New TCompilerIrBlock
		routine.body.source = routine.source
		If Not routine.parameters.length Then owner.defaultConstructorFunctionId = routine.functionId
		constructors.Insert(symbol, routine)
		result.functions :+ [routine]
		Return routine
	End Method

	Method LowerFoldedStringIntrinsic:TCompilerIrExpression(unary:TBoundUnaryExpression, bound:TBoundExpression)
		If Not unary Or Not bound Then Return Null
		Local operation:String = unary.operatorText.ToLower()
		If operation <> "asc" And operation <> "chr" Then Return Null
		Local syntax:TExpressionSyntax = TExpressionSyntax(bound.syntax)
		If Not syntax Then Return Null
		Local constantValue:TConstantValue = TConstantEvaluator.EvaluateExpressionValue(analysis.model, syntax)
		If Not constantValue Then Return Null
		Local literal:TCompilerIrLiteral = New TCompilerIrLiteral
		InitializeExpression(literal, IR_EXPRESSION_LITERAL, bound)
		Select constantValue.kind
			Case CONSTANT_VALUE_INTEGER
				literal.text = String(constantValue.integerValue)
			Case CONSTANT_VALUE_STRING
				literal.text = "~q" + constantValue.stringValue + "~q"
				literal.stringLiteralId = RegisterStringValue(constantValue.stringValue, SourceOf(bound.syntax)).literalId
			Default
				Return Null
		End Select
		Return literal
	End Method

	Method LowerStorageSymbol:TCompilerIrExpression(symbol:TSymbol, bound:TBoundExpression)
		If symbol And (symbol.kind = SYMBOL_CONST Or symbol.kind = SYMBOL_ENUM_MEMBER) Then
			Local constantValue:TConstantValue = analysis.model.SymbolConstantValue(symbol)
			If constantValue Then Return LowerConstantDefault(constantValue, symbol.declaredType, symbol, bound.syntax)
		End If
		Local ownedCapturePlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansBySymbol.ValueForKey(symbol))
		If ownedCapturePlan And ownedCapturePlan.ownerSymbol = currentRoutineSymbol Then Return CaptureFieldAccess(ownedCapturePlan, symbol, bound.semanticType, SourceOf(bound.syntax))
		Local incomingCapturePlan:TCompilerClosureCapturePlan = CaptureSymbolPlan(currentIncomingClosureCapturePlan, symbol)
		If incomingCapturePlan Then Return CaptureFieldAccess(incomingCapturePlan, symbol, bound.semanticType, SourceOf(bound.syntax))
		Local symbolId:String = SymbolId(symbol)
		Local externalGlobal:TCompilerIrExternalGlobal
		If Not symbolId.length Then
			externalGlobal = ResolveExternalGlobal(symbol, bound.syntax)
			If externalGlobal Then symbolId = externalGlobal.symbolId
		End If
		If Not symbolId.length Then
			Local symbolName:String = "<unresolved>"
			If symbol Then symbolName = symbol.QualifiedName()
			AddUnsupported("BMXC1011", TBccMessages.IrLoweringSymbolNotOwnedByLoweredUnit(symbolName), bound.syntax)
			Return Null
		End If
		Local resultSymbol:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
		InitializeExpression(resultSymbol, IR_EXPRESSION_SYMBOL, bound)
		resultSymbol.symbolId = symbolId
		resultSymbol.name = symbol.name
		resultSymbol.isExternal = externalGlobal <> Null
		' Imported compact interfaces retain the callable ABI symbol even when
		' their original bang-marked declaration text is intentionally absent.
		' The visible C declaration remains the exact authority in both cases.
		If externalGlobal And TCallableSemanticType(symbol.declaredType) Then resultSymbol.nativeCallableAbiName = externalGlobal.abiName
		resultSymbol.isByReference = byReferenceSymbols.Contains(symbol)
		Return resultSymbol
	End Method

	Method CaptureEnvironmentReference:TCompilerIrExpression(plan:TCompilerClosureCapturePlan, source:TCompilerSourceLocation)
		If Not plan Or Not plan.environmentClass Or Not currentRoutine Then Return Null
		Local reference:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
		reference.kind = IR_EXPRESSION_SYMBOL
		reference.source = source
		If currentRoutineSymbol = plan.ownerSymbol Then
			reference.semanticType = plan.environmentClass.semanticType
			reference.symbolId = plan.environmentSymbolId
			reference.name = "$closureEnvironment"
			Return reference
		End If
		If Not currentIncomingClosureCapturePlan Or Not currentRoutine.parameters.length Or Not currentRoutine.isClosureInvoke Then Return Null
		Local environmentParameter:TCompilerIrParameter = currentRoutine.parameters[0]
		reference.semanticType = environmentParameter.semanticType
		reference.symbolId = environmentParameter.symbolId
		reference.name = environmentParameter.name
		Local cast:TCompilerIrObjectCast = New TCompilerIrObjectCast
		cast.kind = IR_EXPRESSION_OBJECT_CAST
		cast.semanticType = currentIncomingClosureCapturePlan.environmentClass.semanticType
		cast.source = source
		cast.classId = currentIncomingClosureCapturePlan.environmentClass.classId
		cast.operand = reference
		Return CaptureEnvironmentFromRoot(currentIncomingClosureCapturePlan, plan, cast, source)
	End Method

	Method CaptureEnvironmentFromRoot:TCompilerIrExpression(root:TCompilerClosureCapturePlan, target:TCompilerClosureCapturePlan, expression:TCompilerIrExpression, source:TCompilerSourceLocation)
		If Not root Or Not target Or Not expression Then Return Null
		If root = target Then Return expression
		If Not root.parentPlan Or Not root.parentField Then Return Null
		Local parentExpression:TCompilerIrExpression = CaptureParentFieldAccess(root, expression, source)
		Return CaptureEnvironmentFromRoot(root.parentPlan, target, parentExpression, source)
	End Method

	Method CaptureParentFieldAccess:TCompilerIrFieldAccess(plan:TCompilerClosureCapturePlan, receiver:TCompilerIrExpression, source:TCompilerSourceLocation)
		If Not plan Or Not plan.parentPlan Or Not plan.parentField Or Not receiver Then Return Null
		Local access:TCompilerIrFieldAccess = New TCompilerIrFieldAccess
		access.kind = IR_EXPRESSION_FIELD
		access.semanticType = plan.parentPlan.environmentClass.semanticType
		access.source = source
		access.receiver = receiver
		access.classId = plan.environmentClass.classId
		access.fieldId = plan.parentField.fieldId
		Return access
	End Method

	Function CaptureSymbolPlan:TCompilerClosureCapturePlan(plan:TCompilerClosureCapturePlan, symbol:TSymbol)
		While plan
			If plan.fieldsBySymbol.Contains(symbol) Then Return plan
			plan = plan.parentPlan
		Wend
		Return Null
	End Function

	Function CaptureSelfPlan:TCompilerClosureCapturePlan(plan:TCompilerClosureCapturePlan)
		While plan
			If plan.selfField Then Return plan
			plan = plan.parentPlan
		Wend
		Return Null
	End Function

	Method CaptureFieldAccess:TCompilerIrFieldAccess(plan:TCompilerClosureCapturePlan, symbol:TSymbol, semanticType:TSemanticType, source:TCompilerSourceLocation)
		If Not plan Or Not symbol Then Return Null
		Local captureField:TCompilerIrClassField = TCompilerIrClassField(plan.fieldsBySymbol.ValueForKey(symbol))
		If Not captureField Then Return Null
		Local receiver:TCompilerIrExpression = CaptureEnvironmentReference(plan, source)
		If Not receiver Then Return Null
		Local access:TCompilerIrFieldAccess = New TCompilerIrFieldAccess
		access.kind = IR_EXPRESSION_FIELD
		access.semanticType = TypeName(semanticType)
		access.source = source
		access.receiver = receiver
		access.classId = plan.environmentClass.classId
		access.fieldId = captureField.fieldId
		Return access
	End Method

	Method CaptureSelfFieldAccess:TCompilerIrFieldAccess(plan:TCompilerClosureCapturePlan, source:TCompilerSourceLocation)
		If Not plan Or Not plan.selfField Then Return Null
		Local receiver:TCompilerIrExpression = CaptureEnvironmentReference(plan, source)
		If Not receiver Then Return Null
		Local access:TCompilerIrFieldAccess = New TCompilerIrFieldAccess
		access.kind = IR_EXPRESSION_FIELD
		access.semanticType = TypeName(plan.selfType)
		access.source = source
		access.receiver = receiver
		access.classId = plan.environmentClass.classId
		access.fieldId = plan.selfField.fieldId
		Return access
	End Method

	Method GenericStructConstructorMatches:Int(candidate:TCompilerIrImportedStructRoutine, creation:TBoundNewExpression)
		If Not candidate Or Not candidate.isConstructor Or Not creation Then Return False
		If candidate.parameters.length < creation.arguments.length Then Return False
		If Not creation.resolvedConstructor Then
			For Local index:Int = creation.arguments.length Until candidate.parameters.length
				If Not candidate.parameters[index].isOptional Then Return False
			Next
			Return True
		End If
		If creation.resolvedConstructor.parameterTypes.length <> candidate.parameters.length Then Return False
		For Local index:Int = 0 Until candidate.parameters.length
			Local resolvedType:TSemanticType = creation.resolvedConstructor.parameterTypes[index]
			If Not GenericIrSemanticTypeMatches(candidate.parameters[index].semanticType, resolvedType) Then Return False
		Next
		For Local index:Int = creation.arguments.length Until candidate.parameters.length
			If Not candidate.parameters[index].isOptional Then Return False
		Next
		Return True
	End Method

	Method GenericTypeConstructorMatches:Int(candidate:TCompilerIrImportedConstructor, creation:TBoundNewExpression)
		If Not candidate Or Not creation Then Return False
		If candidate.parameters.length < creation.arguments.length Then Return False
		If Not creation.resolvedConstructor Then
			For Local index:Int = creation.arguments.length Until candidate.parameters.length
				If Not candidate.parameters[index].isOptional Then Return False
			Next
			Return True
		End If
		If creation.resolvedConstructor.parameterTypes.length <> candidate.parameters.length Then Return False
		For Local index:Int = 0 Until candidate.parameters.length
			If Not GenericIrSemanticTypeMatches(candidate.parameters[index].semanticType, creation.resolvedConstructor.parameterTypes[index]) Then Return False
		Next
		For Local index:Int = creation.arguments.length Until candidate.parameters.length
			If Not candidate.parameters[index].isOptional Then Return False
		Next
		Return True
	End Method

	Method LowerEnumIntrinsicCall:TCompilerIrExpression(call:TBoundCallExpression, bound:TBoundExpression)
		If Not call Or Not call.resolvedCall Or Not call.resolvedCall.routine Then Return Null
		Local routine:TSymbol = call.resolvedCall.routine
		If Not routine.containingScope Or Not routine.containingScope.owner Or routine.containingScope.owner.kind <> SYMBOL_ENUM Then Return Null
		Local irEnum:TCompilerIrEnum = EnumForType(routine.containingScope.owner.declaredType)
		If Not irEnum Or Not irEnum.runtimeDescriptor Then Return Null
		Local intrinsicKind:Int
		Select routine.name.ToLower()
			Case "ordinal" intrinsicKind = IR_ENUM_INTRINSIC_ORDINAL
			Case "values" intrinsicKind = IR_ENUM_INTRINSIC_VALUES
			Case "tostring" intrinsicKind = IR_ENUM_INTRINSIC_TO_STRING
			Case "tryconvert" intrinsicKind = IR_ENUM_INTRINSIC_TRY_CONVERT
			Case "fromstring" intrinsicKind = IR_ENUM_INTRINSIC_FROM_STRING
			Default Return Null
		End Select
		Local intrinsic:TCompilerIrEnumIntrinsic = New TCompilerIrEnumIntrinsic
		InitializeExpression(intrinsic, IR_EXPRESSION_ENUM_INTRINSIC, bound)
		intrinsic.intrinsicKind = intrinsicKind
		intrinsic.enumId = irEnum.enumId
		If intrinsicKind = IR_ENUM_INTRINSIC_ORDINAL Or intrinsicKind = IR_ENUM_INTRINSIC_TO_STRING Then
			If Not call.receiver Then
				AddUnsupported("BMXC1103", TBccMessages.IrLoweringEnumInstanceIntrinsicReceiverMissing(routine.name), bound.syntax)
				Return Null
			End If
			intrinsic.receiver = LowerExpression(call.receiver)
			If Not intrinsic.receiver Then Return Null
		End If
		Local argumentsSucceeded:Int = True
		If call.arguments.length Then intrinsic.arguments = LowerResolvedArguments(call.arguments, routine, bound.syntax, argumentsSucceeded)
		If Not argumentsSucceeded Then Return Null
		Return intrinsic
	End Method

	Method LowerIndirectCall:TCompilerIrExpression(call:TBoundCallExpression, bound:TBoundExpression)
		Local callableType:TCallableSemanticType
		Local closureType:TClosureSemanticType
		If call And call.callee Then
			callableType = CallableTypeOf(call.callee)
			closureType = ClosureTypeOf(call.callee)
			If closureType Then callableType = closureType.signature
		End If
		If Not call Or Not call.resolvedCall Then
			AddUnsupported("BMXC1184", TBccMessages.IrLoweringIndirectCallSignatureMissing(), bound.syntax)
			Return Null
		End If
		If Not callableType Or Not IsSupportedCallableType(callableType) Then
			Local callableName:String = "<unresolved>"
			If callableType Then callableName = TypeName(callableType)
			AddUnsupported("BMXC1184", TBccMessages.IrLoweringIndirectCallTargetTypeUnsupported(callableName), bound.syntax)
			Return Null
		End If
		If call.arguments.length <> callableType.parameterTypes.length Then
			AddUnsupported("BMXC1184", TBccMessages.IrLoweringIndirectCallArgumentCountMismatch(callableType.parameterTypes.length, call.arguments.length), bound.syntax)
			Return Null
		End If
		Local indirect:TCompilerIrIndirectCall
		Local closureCall:TCompilerIrClosureCall
		Local loweredArguments:TCompilerIrExpression[] = New TCompilerIrExpression[call.arguments.length]
		If closureType Then
			closureCall = New TCompilerIrClosureCall
			InitializeExpression(closureCall, IR_EXPRESSION_CLOSURE_CALL, bound)
			closureCall.callee = LowerExpression(call.callee)
			If Not closureCall.callee Then Return Null
			closureCall.returnType = TypeName(callableType.returnType)
			closureCall.parameters = CallableParameters(callableType)
			closureCall.arguments = loweredArguments
		Else
			indirect = New TCompilerIrIndirectCall
			InitializeExpression(indirect, IR_EXPRESSION_INDIRECT_CALL, bound)
			indirect.callee = LowerExpression(call.callee)
			If Not indirect.callee Then Return Null
			indirect.returnType = TypeName(callableType.returnType)
			indirect.parameters = CallableParameters(callableType)
			indirect.callingConvention = callableType.callingConvention
			indirect.arguments = loweredArguments
		End If
		For Local index:Int = 0 Until call.arguments.length
			If TBoundOmittedArgumentExpression(call.arguments[index]) Then
				AddUnsupported("BMXC1184", TBccMessages.IrLoweringIndirectCallOmittedArgumentsUnsupported(), bound.syntax)
				Return Null
			End If
			Local requiredStaticArray:TStaticArraySemanticType = TStaticArraySemanticType(callableType.parameterTypes[index])
			If requiredStaticArray Then
				Local actualStaticArray:TStaticArraySemanticType = StaticArrayTypeOf(call.arguments[index])
				If Not actualStaticArray Or Not TGenericRoutineInference.SameType(actualStaticArray, requiredStaticArray) Then
					AddUnsupported("BMXC1022", TBccMessages.IrLoweringCallableStaticArrayArgumentMismatch(index, TypeName(requiredStaticArray)), call.arguments[index].syntax)
					Return Null
				End If
			End If
			Local previousPreserveArgument:Int = preserveStructLValue
			If index < callableType.parameterModes.length And callableType.parameterModes[index] = PARAMETER_PASS_VAR Then preserveStructLValue = True
			loweredArguments[index] = LowerExpression(call.arguments[index])
			preserveStructLValue = previousPreserveArgument
			If Not loweredArguments[index] Then Return Null
			If index < callableType.parameterModes.length And callableType.parameterModes[index] = PARAMETER_PASS_VAR Then
				loweredArguments[index] = AddressOfExpression(loweredArguments[index], TypeName(callableType.parameterTypes[index]), SourceOf(call.arguments[index].syntax))
			End If
		Next
		If closureCall Then Return SequenceClosureCall(closureCall, bound.syntax)
		Return SequenceIndirectCall(indirect, bound.syntax)
	End Method

	Method SequenceClosureCall:TCompilerIrExpression(call:TCompilerIrClosureCall, syntax:TSyntaxNode)
		If Not call Then Return Null
		' Invoke and environment are read separately from the erased object, so
		' materialize even a zero-argument callee to guarantee one evaluation.
		Local calleeMaterialization:TCompilerIrMaterialize = BeginMaterialization(call.callee, syntax)
		call.callee = TemporaryReference(calleeMaterialization, Null, syntax, "closure")
		Local materializations:TCompilerIrMaterialize[] = New TCompilerIrMaterialize[call.arguments.length]
		For Local index:Int = 0 Until call.arguments.length
			If TCompilerIrAddressOf(call.arguments[index]) Then Continue
			If Not CallArgumentHasEvaluationEffect(call.arguments[index]) Then Continue
			Local materialization:TCompilerIrMaterialize = BeginMaterialization(call.arguments[index], syntax)
			materializations[index] = materialization
			call.arguments[index] = TemporaryReference(materialization, Null, syntax, "argument")
		Next
		Local result:TCompilerIrExpression = call
		For Local index:Int = materializations.length - 1 To 0 Step -1
			Local materialization:TCompilerIrMaterialize = materializations[index]
			If Not materialization Then Continue
			materialization.expression = result
			materialization.semanticType = call.semanticType
			result = materialization
		Next
		calleeMaterialization.expression = result
		calleeMaterialization.semanticType = call.semanticType
		Return calleeMaterialization
	End Method

	Method CallableDefault:TCompilerIrCallableDefault(callableType:TCallableSemanticType, source:TCompilerSourceLocation)
		Local value:TCompilerIrCallableDefault = New TCompilerIrCallableDefault
		value.kind = IR_EXPRESSION_CALLABLE_DEFAULT
		value.semanticType = TypeName(callableType)
		value.source = source
		value.returnType = TypeName(callableType.returnType)
		value.parameters = CallableParameters(callableType)
		value.callingConvention = callableType.callingConvention
		Return value
	End Method

	Method CallableTruth:TCompilerIrExpression(bound:TBoundExpression, negate:Int, syntax:TSyntaxNode)
		Local callableType:TCallableSemanticType = TCallableSemanticType(bound.semanticType)
		If Not IsSupportedCallableType(callableType) Then
			AddUnsupported("BMXC1186", TBccMessages.IrLoweringCallableTruthRequiresCompatibleSignature(), syntax)
			Return Null
		End If
		Local truth:TCompilerIrCallableTruth = New TCompilerIrCallableTruth
		truth.kind = IR_EXPRESSION_CALLABLE_TRUTH
		truth.semanticType = "Int"
		truth.source = SourceOf(syntax)
		Local loweredOperand:TCompilerIrExpression = LowerExpression(bound)
		If Not loweredOperand Then Return Null
		Local materialization:TCompilerIrMaterialize = TCompilerIrMaterialize(loweredOperand)
		If materialization Then
			truth.operand = materialization.expression
			materialization.expression = truth
			materialization.semanticType = "Int"
		Else
			truth.operand = loweredOperand
		End If
		truth.returnType = TypeName(callableType.returnType)
		truth.parameters = CallableParameters(callableType)
		truth.callingConvention = callableType.callingConvention
		truth.negate = negate
		If materialization Then Return materialization
		Return truth
	End Method

	Method IsCallableStorageReference:Int(bound:TBoundExpression)
		Local symbol:TBoundSymbolExpression = TBoundSymbolExpression(bound)
		If symbol And symbol.symbol And TCallableSemanticType(bound.semanticType) Then
			If symbol.symbol.kind = SYMBOL_PARAMETER Or symbol.symbol.kind = SYMBOL_LOCAL Or symbol.symbol.kind = SYMBOL_GLOBAL Then Return True
			If symbol.symbol.kind = SYMBOL_FIELD And (fieldsBySymbol.Contains(symbol.symbol) Or IsImportedFieldSymbol(symbol.symbol)) Then Return True
		End If
		Local member:TBoundMemberExpression = TBoundMemberExpression(bound)
		Return member And member.access And member.access.member And TCallableSemanticType(bound.semanticType) And (fieldsBySymbol.Contains(member.access.member) Or IsImportedFieldSymbol(member.access.member))
	End Method

	Method LowerInterfaceCall:TCompilerIrExpression(call:TBoundCallExpression, irInterface:TCompilerIrInterface, interfaceMethod:TCompilerIrInterfaceMethod, bound:TBoundExpression)
		If Not call.receiver Or Not irInterface Then
			AddUnsupported("BMXC1165", TBccMessages.IrLoweringInterfaceCallReceiverMissing(), bound.syntax)
			Return Null
		End If
		Local resultCall:TCompilerIrCall = New TCompilerIrCall
		InitializeExpression(resultCall, IR_EXPRESSION_CALL, bound)
		resultCall.functionId = irInterface.interfaceId + "." + interfaceMethod.slotId
		resultCall.functionName = interfaceMethod.name
		resultCall.dispatchKind = IR_CALL_DISPATCH_INTERFACE
		resultCall.interfaceId = irInterface.interfaceId
		resultCall.interfaceSlotId = interfaceMethod.slotId
		Local loweredReceiver:TCompilerIrExpression = LowerExpression(call.receiver)
		If Not loweredReceiver Then Return Null
		Local materialization:TCompilerIrMaterialize
		If IsStableReceiver(loweredReceiver) Then
			resultCall.receiver = loweredReceiver
		Else
			materialization = BeginMaterialization(loweredReceiver, bound.syntax)
			resultCall.receiver = TemporaryReference(materialization, call.receiver, bound.syntax)
		End If
		Local argumentsSucceeded:Int
		resultCall.arguments = LowerResolvedArguments(call.arguments, call.resolvedCall.routine, bound.syntax, argumentsSucceeded, call.resolvedCall)
		If Not argumentsSucceeded Then Return Null
		If materialization Then
			materialization.expression = resultCall
			materialization.semanticType = resultCall.semanticType
			Return materialization
		End If
		Return resultCall
	End Method

	Method LowerInterfaceSuperCall:TCompilerIrExpression(call:TBoundCallExpression, irInterface:TCompilerIrInterface, interfaceMethod:TCompilerIrInterfaceMethod, bound:TBoundExpression)
		If Not call.resolvedCall Or Not call.resolvedCall.routine Or call.resolvedCall.routine.interfaceMethodKind <> INTERFACE_METHOD_DEFAULT Then
			AddUnsupported("BMXC1168", TBccMessages.IrLoweringInterfaceSuperCallRequiresDefaultMethod(), bound.syntax)
			Return Null
		End If
		Local target:TCompilerIrFunction = TCompilerIrFunction(functionsBySymbol.ValueForKey(call.resolvedCall.routine))
		Local targetAbiName:String
		If Not target Then targetAbiName = call.resolvedCall.routine.externalName
		If Not target And Not targetAbiName.length Then
			AddUnsupported("BMXC1168", TBccMessages.IrLoweringInterfaceSuperCallImplementationMissing(), bound.syntax)
			Return Null
		End If
		Local resultCall:TCompilerIrCall = New TCompilerIrCall
		InitializeExpression(resultCall, IR_EXPRESSION_CALL, bound)
		resultCall.dispatchKind = IR_CALL_DISPATCH_INTERFACE_SUPER
		If target Then resultCall.functionId = target.functionId Else resultCall.functionAbiName = targetAbiName
		resultCall.functionName = interfaceMethod.name
		resultCall.receiver = LowerExpression(call.receiver)
		If Not resultCall.receiver Then Return Null
		Local argumentsSucceeded:Int
		resultCall.arguments = LowerResolvedArguments(call.arguments, call.resolvedCall.routine, bound.syntax, argumentsSucceeded, call.resolvedCall)
		If Not argumentsSucceeded Then Return Null
		Return resultCall
	End Method

	Method LowerFieldAccess:TCompilerIrExpression(receiver:TBoundExpression, symbol:TSymbol, bound:TBoundExpression)
		Local receiverLayoutType:TSemanticType = receiver.semanticType
		Local receiverPointer:TPointerSemanticType = TPointerSemanticType(receiver.semanticType)
		If receiverPointer Then receiverLayoutType = receiverPointer.elementType
		Local irField:TCompilerIrClassField = TCompilerIrClassField(fieldsBySymbol.ValueForKey(symbol))
		Local structField:TCompilerIrStructField = TCompilerIrStructField(structFieldsBySymbol.ValueForKey(symbol))
		Local importedStructField:TCompilerIrImportedField
		If IsImportedStructFieldSymbol(symbol) Then
			Local importedStructOwner:TCompilerIrImportedStruct = ImportedStructForType(receiverLayoutType)
			If importedStructOwner And importedStructOwner.isGenericSpecialization Then
				importedStructField = GenericImportedStructField(importedStructOwner, symbol)
			Else
				importedStructOwner = EnsureImportedStruct(symbol.containingScope.owner)
				If importedStructOwner Then importedStructField = TCompilerIrImportedField(importedStructFieldsBySymbol.ValueForKey(symbol))
			End If
		End If
		If Not structField Then
			If Not importedStructField Then
				Local genericStructOwner:TCompilerIrImportedStruct = TCompilerIrImportedStruct(genericStructsByTypeName.ValueForKey(TypeName(receiver.semanticType).ToLower()))
				If genericStructOwner Then importedStructField = GenericImportedStructField(genericStructOwner, symbol)
			End If
		End If
		Local importedFieldRecord:TCompilerIrImportedField
		If Not structField And Not importedStructField Then
			Local genericOwner:TCompilerIrImportedClass = ImportedClassForType(receiver.semanticType)
			If Not genericOwner Or Not genericOwner.isGenericSpecialization Then genericOwner = GenericImportedBaseForType(receiver.semanticType, symbol.containingScope.owner)
			importedFieldRecord = GenericImportedField(genericOwner, symbol, receiver.semanticType)
			If importedFieldRecord Then
				irField = Null
			Else If Not irField And IsImportedFieldSymbol(symbol) Then
				importedFieldRecord = ImportedField(symbol, bound.syntax)
				If Not importedFieldRecord Then Return Null
			End If
		End If
		Local owner:TCompilerIrClass
		Local ownerStruct:TCompilerIrStruct
		Local importedOwnerStruct:TCompilerIrImportedStruct
		Local importedOwner:TCompilerIrImportedClass
		If irField Then owner = ClassForType(receiver.semanticType)
		If structField Then ownerStruct = StructForType(receiverLayoutType)
		If importedStructField Then importedOwnerStruct = ImportedStructForType(receiverLayoutType)
		If importedFieldRecord Then importedOwner = ImportedClassForType(receiver.semanticType)
		If importedFieldRecord And Not importedOwner Then
			owner = ClassForType(receiver.semanticType)
			If owner And Not ClassDerivesFromImported(owner, importedFieldRecord.declaringImportedClassId) Then owner = Null
		End If
		If (Not irField And Not structField And Not importedStructField And Not importedFieldRecord) Or (irField And Not owner) Or (structField And Not ownerStruct) Or (importedStructField And Not importedOwnerStruct) Or (importedFieldRecord And Not importedOwner And Not owner) Then
			Local layoutDetail:String = "receiver '" + TypeName(receiverLayoutType) + "', field '" + symbol.name + "'"
			If importedFieldRecord Then
				layoutDetail :+ ", declaring imported class '" + importedFieldRecord.declaringImportedClassId + "'"
				Local declaringLayout:TCompilerIrImportedClass = ImportedClassById(importedFieldRecord.declaringImportedClassId)
				If declaringLayout Then layoutDetail :+ " (" + declaringLayout.name + ", " + declaringLayout.abiName + ")"
			End If
			Local sourceLayout:TCompilerIrClass = ClassForType(receiverLayoutType)
			If sourceLayout Then
				layoutDetail :+ ", source imported base '" + sourceLayout.baseImportedClassId + "'"
				Local sourceBaseLayout:TCompilerIrImportedClass = ImportedClassById(sourceLayout.baseImportedClassId)
				If sourceBaseLayout Then layoutDetail :+ " (" + sourceBaseLayout.name + ", " + sourceBaseLayout.abiName + ")"
			End If
			AddUnsupported("BMXC1146", TBccMessages.IrLoweringFieldAccessOutsideObjectLayout(layoutDetail), bound.syntax)
			Return Null
		End If
		Local access:TCompilerIrFieldAccess = New TCompilerIrFieldAccess
		InitializeExpression(access, IR_EXPRESSION_FIELD, bound)
		access.receiverIsPointer = receiverPointer <> Null
		Local loweredReceiver:TCompilerIrExpression = LowerExpression(receiver)
		If Not loweredReceiver Then Return Null
		Local materialization:TCompilerIrMaterialize = TCompilerIrMaterialize(loweredReceiver)
		If materialization Then
			' A C comma expression is not an lvalue. Keep sequencing outside
			' nested field access so assignments and Var arguments remain
			' addressable after materializing their object receiver.
			access.receiver = materialization.expression
		Else If IsStableReceiver(loweredReceiver) Or (preserveStructLValue And (structField Or importedStructField)) Then
			access.receiver = loweredReceiver
		Else
			materialization = BeginMaterialization(loweredReceiver, bound.syntax)
			access.receiver = TemporaryReference(materialization, receiver, bound.syntax)
		End If
		If importedFieldRecord Then
			access.importedFieldId = importedFieldRecord.fieldId
		Else If importedStructField Then
			access.importedFieldId = importedStructField.fieldId
			access.importedStructId = importedOwnerStruct.importedStructId
		Else If structField Then
			access.structId = ownerStruct.structId
			access.fieldId = structField.fieldId
		Else
			access.classId = irField.declaringClassId
			access.fieldId = irField.fieldId
		End If
		If materialization Then
			materialization.expression = access
			materialization.semanticType = access.semanticType
			Return materialization
		End If
		Return access
	End Method

	Method GenericImportedStructField:TCompilerIrImportedField(importedStruct:TCompilerIrImportedStruct, symbol:TSymbol)
		If Not importedStruct Then Return Null
		If Not symbol Then Return Null
		For Local fieldRecord:TCompilerIrImportedField = EachIn importedStruct.fields
			If fieldRecord.name.ToLower() = symbol.name.ToLower() Then Return fieldRecord
		Next
		Return Null
	End Method

	Method GenericImportedField:TCompilerIrImportedField(importedClass:TCompilerIrImportedClass, symbol:TSymbol, receiverType:TSemanticType)
		If Not importedClass Or Not importedClass.isGenericSpecialization Or Not symbol Or Not symbol.containingScope Then Return Null
		Local owner:TSymbol = symbol.containingScope.owner
		If Not owner Then Return Null
		Local declaringClass:TCompilerIrImportedClass = GenericImportedBaseForType(receiverType, owner)
		Local ownerAbi:String
		If declaringClass Then
			ownerAbi = declaringClass.abiName
		Else
			ownerAbi = TCompilerDirectMethodAbi.OwnerAbiName(analysis.model, owner)
		End If
		Local fieldAbi:String = TCompilerAbiNamer.FieldName(ownerAbi, symbol.name)
		For Local fieldRecord:TCompilerIrImportedField = EachIn importedClass.fields
			If fieldRecord.abiName = fieldAbi Then Return fieldRecord
		Next
		Return Null
	End Method

	Method ClassDerivesFromImported:Int(irClass:TCompilerIrClass, importedClassId:String)
		If Not irClass Or Not importedClassId.length Then Return False
		If irClass.baseImportedClassId.length Then
			Local importedBase:TCompilerIrImportedClass = ImportedClassById(irClass.baseImportedClassId)
			If ImportedClassDerivesFrom(importedBase, importedClassId) Then Return True
		End If
		If irClass.baseClassId.length Then Return ClassDerivesFromImported(ClassById(irClass.baseClassId), importedClassId)
		Return False
	End Method

	Method ImportedClassDerivesFrom:Int(importedClass:TCompilerIrImportedClass, importedClassId:String)
		If Not importedClass Or Not importedClassId.length Then Return False
		If importedClass.importedClassId = importedClassId Then Return True
		If importedClass.baseImportedClassId.length Then Return ImportedClassDerivesFrom(ImportedClassById(importedClass.baseImportedClassId), importedClassId)
		Return False
	End Method

	Function IsImportedStructFieldSymbol:Int(symbol:TSymbol)
		Return symbol And symbol.kind = SYMBOL_FIELD And symbol.isImported And symbol.containingScope And symbol.containingScope.owner And symbol.containingScope.owner.kind = SYMBOL_STRUCT And symbol.containingScope.owner.isImported
	End Function

	Method IsStableReceiver:Int(expression:TCompilerIrExpression)
		Return TCompilerIrSymbolReference(expression) <> Null
	End Method

	Method IsStableBoundReceiver:Int(expression:TBoundExpression)
		If TBoundSelfExpression(expression) Then Return True
		If TBoundSymbolExpression(expression) Then Return True
		Local conversion:TBoundConversionExpression = TBoundConversionExpression(expression)
		If conversion And conversion.operand Then Return IsStableBoundReceiver(conversion.operand)
		Local passthrough:TBoundPassthroughExpression = TBoundPassthroughExpression(expression)
		If passthrough And passthrough.operand Then Return IsStableBoundReceiver(passthrough.operand)
		Local member:TBoundMemberExpression = TBoundMemberExpression(expression)
		Return member And member.receiver And member.access And member.access.member And member.access.member.kind = SYMBOL_FIELD And IsStableBoundReceiver(member.receiver)
	End Method

	Method IsStableBoundIndexTarget:Int(indexed:TBoundIndexExpression)
		If Not indexed Or Not indexed.receiver Or Not IsStableBoundReceiver(indexed.receiver) Then Return False
		For Local index:TBoundExpression = EachIn indexed.indexes
			If Not TBoundLiteralExpression(index) And Not IsStableBoundReceiver(index) Then Return False
		Next
		Return True
	End Method

	Function IsStaticMemberQualifier:Int(expression:TBoundExpression)
		If TBoundSelfExpression(expression) Then Return True
		Local symbol:TBoundSymbolExpression = TBoundSymbolExpression(expression)
		If Not symbol Or Not symbol.symbol Then Return False
		Return symbol.symbol.kind = SYMBOL_TYPE Or symbol.symbol.kind = SYMBOL_STRUCT Or symbol.symbol.kind = SYMBOL_INTERFACE Or symbol.symbol.kind = SYMBOL_MODULE
	End Function

	Method IsAddressableExpression:Int(expression:TCompilerIrExpression)
		Return TCompilerIrSymbolReference(expression) <> Null Or TCompilerIrFieldAccess(expression) <> Null Or TCompilerIrArrayElement(expression) <> Null
	End Method

	Method LowerAddressableExpression:TCompilerIrExpression(expression:TBoundExpression)
		' Existing loop variables may retain an identity type ascription from
		' legacy headers such as `For index:Int = ...`. The ascription describes
		' the target but does not turn its storage into a converted temporary.
		Local value:TBoundExpression = expression
		Local conversion:TBoundConversionExpression = TBoundConversionExpression(value)
		While conversion And conversion.conversionKind = CONVERSION_IDENTITY
			value = conversion.operand
			conversion = TBoundConversionExpression(value)
		Wend
		Return LowerExpression(value)
	End Method

	Method BeginMaterialization:TCompilerIrMaterialize(value:TCompilerIrExpression, syntax:TSyntaxNode)
		Local materialization:TCompilerIrMaterialize = New TCompilerIrMaterialize
		materialization.kind = IR_EXPRESSION_MATERIALIZE
		materialization.source = SourceOf(syntax)
		materialization.temporaryId = NewTemporaryId()
		materialization.temporaryType = value.semanticType
		materialization.value = value
		Return materialization
	End Method

	Method SequenceStringConcat:TCompilerIrExpression(concat:TCompilerIrStringConcat, syntax:TSyntaxNode)
		If Not concat Or Not concat.left Then Return concat
		' A concatenation allocates. Materialize its left operand before evaluating
		' the right so managed backends can root the value across a second nested
		' concatenation or allocation-capable call.
		Local materialization:TCompilerIrMaterialize = BeginMaterialization(concat.left, syntax)
		concat.left = TemporaryReference(materialization, Null, syntax, "string_left")
		materialization.expression = concat
		materialization.semanticType = concat.semanticType
		Return materialization
	End Method

	Method SequenceArrayConcat:TCompilerIrExpression(concat:TCompilerIrArrayConcat, syntax:TSyntaxNode)
		If Not concat Or Not concat.left Then Return concat
		' Array concatenation allocates just like String concatenation. Preserve the
		' left value in a rooted temporary while the right operand is evaluated.
		Local materialization:TCompilerIrMaterialize = BeginMaterialization(concat.left, syntax)
		concat.left = TemporaryReference(materialization, Null, syntax, "array_left")
		materialization.expression = concat
		materialization.semanticType = concat.semanticType
		Return materialization
	End Method

	Method LowerStructComparison:TCompilerIrExpression(operation:String, leftOperand:TBoundExpression, rightOperand:TBoundExpression, bound:TBoundExpression)
		Local comparison:TCompilerIrBinary = New TCompilerIrBinary
		InitializeExpression(comparison, IR_EXPRESSION_BINARY, bound)
		comparison.operatorText = operation
		comparison.left = LowerExpression(leftOperand)
		comparison.right = LowerExpression(rightOperand)
		If Not comparison.left Or Not comparison.right Then Return Null
		If Not CallArgumentHasEvaluationEffect(comparison.left) And Not CallArgumentHasEvaluationEffect(comparison.right) Then Return comparison
		Local leftValue:TCompilerIrMaterialize = BeginMaterialization(comparison.left, bound.syntax)
		Local rightValue:TCompilerIrMaterialize = BeginMaterialization(comparison.right, bound.syntax)
		comparison.left = TemporaryReference(leftValue, leftOperand, bound.syntax)
		comparison.right = TemporaryReference(rightValue, rightOperand, bound.syntax)
		rightValue.expression = comparison
		rightValue.semanticType = comparison.semanticType
		leftValue.expression = rightValue
		leftValue.semanticType = comparison.semanticType
		Return leftValue
	End Method

	Method SequenceResolvedArguments:TCompilerIrExpression(owner:TCompilerIrExpression, arguments:TCompilerIrExpression[], routine:TSymbol, syntax:TSyntaxNode, resolvedParameters:TCompilerIrParameter[] = Null)
		If Not owner Or Not routine Or arguments.length < 2 Then Return owner
		Local requiresSequencing:Int
		For Local argument:TCompilerIrExpression = EachIn arguments
			If CallArgumentHasEvaluationEffect(argument) Then
				requiresSequencing = True
				Exit
			End If
		Next
		If Not requiresSequencing Then Return owner
		' C leaves function-argument evaluation order unspecified. Preserve the
		' language's left-to-right rule in shared IR whenever an argument is a
		' computed expression. Var arguments remain address expressions until the
		' IR has a distinct pointer-temporary type.
		Local materializations:TCompilerIrMaterialize[] = New TCompilerIrMaterialize[arguments.length]
		Local parameterCount:Int = routine.parameters.length
		If resolvedParameters Then parameterCount = resolvedParameters.length
		Local parameterOffset:Int = arguments.length - parameterCount
		For Local index:Int = 0 Until arguments.length
			If TCompilerIrAddressOf(arguments[index]) Then Continue
			Local addressValue:TCompilerIrAddressOf = MaterializedAddressExpression(arguments[index])
			Local parameterIndex:Int = index - parameterOffset
			Local callableType:TCallableSemanticType
			Local resolvedParameter:TCompilerIrParameter
			If resolvedParameters And parameterIndex >= 0 And parameterIndex < resolvedParameters.length Then resolvedParameter = resolvedParameters[parameterIndex]
			If Not resolvedParameter And parameterIndex >= 0 And parameterIndex < routine.parameters.length Then callableType = TCallableSemanticType(routine.parameters[parameterIndex].semanticType)
			' Callable Var values still need a declarator-aware pointer temporary.
			' Preserve their address expression until that representation exists.
			If addressValue And (callableType Or (resolvedParameter And resolvedParameter.callableReturnType.length)) Then Continue
			Local materialization:TCompilerIrMaterialize = BeginMaterialization(arguments[index], syntax)
			If addressValue Then materialization.temporaryIsAddress = True
			If resolvedParameter And resolvedParameter.callableReturnType.length Then
				materialization.temporaryCallableReturnType = resolvedParameter.callableReturnType
				materialization.temporaryCallableParameters = resolvedParameter.callableParameters
				materialization.temporaryCallableCallingConvention = resolvedParameter.callableCallingConvention
			Else If parameterIndex >= 0 And parameterIndex < routine.parameters.length Then
				If callableType Then
					materialization.temporaryCallableReturnType = TypeName(callableType.returnType)
					materialization.temporaryCallableParameters = CallableParameters(callableType)
					materialization.temporaryCallableCallingConvention = callableType.callingConvention
				End If
			End If
			materializations[index] = materialization
			arguments[index] = TemporaryReference(materialization, Null, syntax, "argument")
		Next
		Local result:TCompilerIrExpression = owner
		For Local index:Int = materializations.length - 1 To 0 Step -1
			Local materialization:TCompilerIrMaterialize = materializations[index]
			If Not materialization Then Continue
			materialization.expression = result
			materialization.semanticType = owner.semanticType
			result = materialization
		Next
		Return result
	End Method

	Method SequenceIndirectCall:TCompilerIrExpression(call:TCompilerIrIndirectCall, syntax:TSyntaxNode)
		If Not call Or call.arguments.length = 0 Then Return call
		Local requiresSequencing:Int = CallArgumentHasEvaluationEffect(call.callee)
		For Local argument:TCompilerIrExpression = EachIn call.arguments
			If CallArgumentHasEvaluationEffect(argument) Then
				requiresSequencing = True
				Exit
			End If
		Next
		If Not requiresSequencing Then Return call

		' The callable expression is evaluated before its arguments in BlitzMax,
		' but C does not order the callee and argument subexpressions either.
		Local calleeMaterialization:TCompilerIrMaterialize = BeginMaterialization(call.callee, syntax)
		Local externalCallee:TCompilerIrSymbolReference = TCompilerIrSymbolReference(call.callee)
		If externalCallee And externalCallee.nativeCallableAbiName.length Then
			calleeMaterialization.temporaryNativeCallableAbiName = externalCallee.nativeCallableAbiName
		Else
			calleeMaterialization.temporaryCallableReturnType = call.returnType
			calleeMaterialization.temporaryCallableParameters = call.parameters
			calleeMaterialization.temporaryCallableCallingConvention = call.callingConvention
		End If
		call.callee = TemporaryReference(calleeMaterialization, Null, syntax, "callable")

		Local materializations:TCompilerIrMaterialize[] = New TCompilerIrMaterialize[call.arguments.length]
		For Local index:Int = 0 Until call.arguments.length
			If TCompilerIrAddressOf(call.arguments[index]) Then Continue
			Local addressValue:TCompilerIrAddressOf = MaterializedAddressExpression(call.arguments[index])
			If addressValue And index < call.parameters.length And call.parameters[index].callableReturnType.length Then Continue
			Local materialization:TCompilerIrMaterialize = BeginMaterialization(call.arguments[index], syntax)
			If addressValue Then materialization.temporaryIsAddress = True
			If index < call.parameters.length And call.parameters[index].callableReturnType.length Then
				materialization.temporaryCallableReturnType = call.parameters[index].callableReturnType
				materialization.temporaryCallableParameters = call.parameters[index].callableParameters
				materialization.temporaryCallableCallingConvention = call.parameters[index].callableCallingConvention
			End If
			materializations[index] = materialization
			call.arguments[index] = TemporaryReference(materialization, Null, syntax, "argument")
		Next

		Local result:TCompilerIrExpression = call
		For Local index:Int = materializations.length - 1 To 0 Step -1
			Local materialization:TCompilerIrMaterialize = materializations[index]
			If Not materialization Then Continue
			materialization.expression = result
			materialization.semanticType = call.semanticType
			result = materialization
		Next
		calleeMaterialization.expression = result
		calleeMaterialization.semanticType = call.semanticType
		Return calleeMaterialization
	End Method

	Function MaterializedAddressExpression:TCompilerIrAddressOf(expression:TCompilerIrExpression)
		Local current:TCompilerIrExpression = expression
		Local materialization:TCompilerIrMaterialize = TCompilerIrMaterialize(current)
		While materialization
			current = materialization.expression
			materialization = TCompilerIrMaterialize(current)
		Wend
		Return TCompilerIrAddressOf(current)
	End Function

	Function CallArgumentHasEvaluationEffect:Int(argument:TCompilerIrExpression)
		If TCompilerIrCall(argument) Or TCompilerIrIndirectCall(argument) Or TCompilerIrClosureCall(argument) Or TCompilerIrMaterialize(argument) Or TCompilerIrObjectNew(argument) Or TCompilerIrStructNew(argument) Then Return True
		Local closureLiteral:TCompilerIrClosureLiteral = TCompilerIrClosureLiteral(argument)
		If closureLiteral Then Return closureLiteral.environment <> Null
		Local binary:TCompilerIrBinary = TCompilerIrBinary(argument)
		If binary Then Return CallArgumentHasEvaluationEffect(binary.left) Or CallArgumentHasEvaluationEffect(binary.right)
		Local pointerBinary:TCompilerIrPointerBinary = TCompilerIrPointerBinary(argument)
		If pointerBinary Then Return CallArgumentHasEvaluationEffect(pointerBinary.left) Or CallArgumentHasEvaluationEffect(pointerBinary.right)
		Local concat:TCompilerIrStringConcat = TCompilerIrStringConcat(argument)
		If concat Then Return CallArgumentHasEvaluationEffect(concat.left) Or CallArgumentHasEvaluationEffect(concat.right)
		Local comparison:TCompilerIrStringCompare = TCompilerIrStringCompare(argument)
		If comparison Then Return CallArgumentHasEvaluationEffect(comparison.left) Or CallArgumentHasEvaluationEffect(comparison.right)
		Local conversion:TCompilerIrConversion = TCompilerIrConversion(argument)
		If conversion Then Return CallArgumentHasEvaluationEffect(conversion.operand)
		Local fieldAccess:TCompilerIrFieldAccess = TCompilerIrFieldAccess(argument)
		If fieldAccess Then Return CallArgumentHasEvaluationEffect(fieldAccess.receiver)
		Local address:TCompilerIrAddressOf = TCompilerIrAddressOf(argument)
		If address Then Return CallArgumentHasEvaluationEffect(address.operand)
		Return False
	End Function

	Method AddressOfExpression:TCompilerIrExpression(operand:TCompilerIrExpression, semanticType:String, source:TCompilerSourceLocation)
		Local address:TCompilerIrAddressOf = New TCompilerIrAddressOf
		address.kind = IR_EXPRESSION_ADDRESS_OF
		address.semanticType = semanticType
		address.source = source
		' A reference-compatible Var argument describes a pointer conversion on
		' the address of the original storage, not a value conversion whose
		' temporary result can be addressed.
		Local referenceConversion:TCompilerIrConversion = TCompilerIrConversion(operand)
		If referenceConversion And referenceConversion.conversionKind = CONVERSION_VAR_REFERENCE Then
			operand = referenceConversion.operand
			address.castStorageAddress = True
		End If
		Local materialization:TCompilerIrMaterialize = TCompilerIrMaterialize(operand)
		If materialization Then
			address.operand = materialization.expression
			materialization.expression = address
			materialization.semanticType = semanticType
			Return materialization
		End If
		address.operand = operand
		Return address
	End Method

	Method TemporaryReference:TCompilerIrSymbolReference(materialization:TCompilerIrMaterialize, bound:TBoundExpression, syntax:TSyntaxNode, name:String = "receiver")
		Local reference:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
		reference.kind = IR_EXPRESSION_SYMBOL
		reference.semanticType = materialization.temporaryType
		reference.source = SourceOf(syntax)
		reference.symbolId = materialization.temporaryId
		reference.name = name
		Return reference
	End Method

	Method LowerCondition:TCompilerIrExpression(bound:TBoundExpression)
		If TCallableSemanticType(bound.semanticType) Then Return CallableTruth(bound, False, bound.syntax)
		If TClosureSemanticType(bound.semanticType) Then Return ManagedTruth(bound, False, bound.syntax, IR_MANAGED_REFERENCE_CLOSURE)
		If IsStringType(bound.semanticType) Then Return ManagedTruth(bound, False, bound.syntax)
		If IsArrayType(bound.semanticType) Then Return ManagedTruth(bound, False, bound.syntax, IR_MANAGED_REFERENCE_ARRAY)
		If IsObjectReferenceType(bound.semanticType) Then Return ManagedTruth(bound, False, bound.syntax, IR_MANAGED_REFERENCE_OBJECT)
		If StructForType(bound.semanticType) Or ImportedStructForType(bound.semanticType) Then Return StructTruth(False, bound.syntax)
		Return LowerExpression(bound)
	End Method

	Method LowerContextualExpression:TCompilerIrExpression(bound:TBoundExpression, targetType:TSemanticType)
		If Not bound Or Not IsNullType(bound.semanticType) Then Return LowerExpression(bound)
		If IsStringType(targetType) Then Return ManagedDefault(TypeName(targetType), IR_MANAGED_REFERENCE_STRING, SourceOf(bound.syntax))
		If IsArrayType(targetType) Then Return ManagedDefault(TypeName(targetType), IR_MANAGED_REFERENCE_ARRAY, SourceOf(bound.syntax))
		If TClosureSemanticType(targetType) Then Return ManagedDefault(TypeName(targetType), IR_MANAGED_REFERENCE_CLOSURE, SourceOf(bound.syntax))
		If IsExternInterfaceType(targetType) Then Return ScalarDefault(TypeName(targetType), SourceOf(bound.syntax))
		' Null conversion depends on the semantic managed-value category, not on
		' whether an imported class layout happened to be materialized already.
		' Every nominal Type and Interface uses the object sentinel invariant.
		If IsManagedReferenceType(targetType) Then Return ManagedDefault(TypeName(targetType), IR_MANAGED_REFERENCE_OBJECT, SourceOf(bound.syntax))
		If IsPointerType(targetType) Or TCallableSemanticType(targetType) Then Return ScalarDefault(TypeName(targetType), SourceOf(bound.syntax))
		If IsNumericType(targetType) Or EnumForType(targetType) Then Return ScalarDefault(TypeName(targetType), SourceOf(bound.syntax))
		Return LowerExpression(bound)
	End Method

	Method LowerAssertMessage:TCompilerIrExpression(bound:TBoundExpression, syntax:TSyntaxNode)
		If IsStringType(bound.semanticType) Then Return LowerExpression(bound)
		Local messageEnum:TCompilerIrEnum = EnumForType(bound.semanticType)
		If messageEnum Then
			Local enumToString:TCompilerIrEnumIntrinsic = New TCompilerIrEnumIntrinsic
			enumToString.kind = IR_EXPRESSION_ENUM_INTRINSIC
			enumToString.semanticType = "String"
			enumToString.source = SourceOf(bound.syntax)
			enumToString.intrinsicKind = IR_ENUM_INTRINSIC_TO_STRING
			enumToString.enumId = messageEnum.enumId
			enumToString.receiver = LowerExpression(bound)
			Return enumToString
		End If
		If IsNumericType(bound.semanticType) Then Return LowerStringOperand(bound)
		AddUnsupported("BMXC1205", TBccMessages.IrLoweringAssertMessageTypeNotConvertibleToString(TypeName(bound.semanticType)), syntax)
		Return Null
	End Method

	Method StringValueExpression:TCompilerIrLiteral(value:String, source:TCompilerSourceLocation)
		Local literal:TCompilerIrLiteral = New TCompilerIrLiteral
		literal.kind = IR_EXPRESSION_LITERAL
		literal.semanticType = "String"
		literal.source = source
		literal.stringLiteralId = RegisterStringValue(value, source).literalId
		Return literal
	End Method

	Method IsAssertConditionType:Int(semanticType:TSemanticType)
		If Not semanticType Then Return False
		If StructForType(semanticType) Or ImportedStructForType(semanticType) Or TStaticArraySemanticType(semanticType) Then Return False
		If TCallableSemanticType(semanticType) Then Return IsSupportedCallableType(TCallableSemanticType(semanticType))
		If TClosureSemanticType(semanticType) Then Return IsSupportedClosureType(TClosureSemanticType(semanticType))
		Return IsSupportedValueType(semanticType)
	End Method

	Method IsAssertMessageType:Int(semanticType:TSemanticType)
		Return IsStringType(semanticType) Or IsNumericType(semanticType) Or EnumForType(semanticType) <> Null
	End Method

	Method LowerResolvedArguments:TCompilerIrExpression[](arguments:TBoundExpression[], routine:TSymbol, useSyntax:TSyntaxNode, succeeded:Int Var, resolvedCall:TResolvedCall = Null)
		succeeded = False
		If Not routine Then
			AddUnsupported("BMXC1180", TBccMessages.IrLoweringResolvedCallRoutineMissing(), useSyntax)
			Return New TCompilerIrExpression[0]
		End If
		Local resultArguments:TCompilerIrExpression[] = New TCompilerIrExpression[routine.parameters.length]
		For Local index:Int = 0 Until routine.parameters.length
			Local boundArgument:TBoundExpression
			If index < arguments.length Then boundArgument = arguments[index]
			If boundArgument And Not TBoundOmittedArgumentExpression(boundArgument) Then
				Local requiredParameterType:TSemanticType = routine.parameters[index].semanticType
				If routine.parameters[index].symbol And routine.parameters[index].symbol.declaredType Then requiredParameterType = routine.parameters[index].symbol.declaredType
				Local requiredStaticArray:TStaticArraySemanticType = TStaticArraySemanticType(requiredParameterType)
				If requiredStaticArray Then
					Local actualStaticArray:TStaticArraySemanticType = StaticArrayTypeOf(boundArgument)
					If Not actualStaticArray Or Not TGenericRoutineInference.SameType(actualStaticArray, requiredStaticArray) Then
						AddUnsupported("BMXC1022", TBccMessages.IrLoweringStaticArrayArgumentMismatch(index, TypeName(requiredStaticArray)), boundArgument.syntax)
						Return resultArguments
					End If
				End If
				Local previousPreserveArgument:Int = preserveStructLValue
				If routine.parameters[index].passingMode = PARAMETER_PASS_VAR Then preserveStructLValue = True
				If routine.parameters[index].passingMode = PARAMETER_PASS_VAR Then
					resultArguments[index] = LowerExpression(boundArgument)
				Else
					' The binder may retain an unconverted Null operand for a selected
					' overload. Lower it using the chosen parameter type so managed
					' sentinels and scalar defaults remain explicit in typed IR.
					resultArguments[index] = LowerContextualExpression(boundArgument, requiredParameterType)
				End If
				preserveStructLValue = previousPreserveArgument
				If routine.parameters[index].passingMode = PARAMETER_PASS_VAR Then
					' A generic Interface method retains open parameter symbols on its
					' declaration. Calls through a closed receiver must use the selected
					' substituted parameter type for the Var-address IR identity.
					Local addressParameterType:TSemanticType = requiredParameterType
					If resolvedCall And index < resolvedCall.parameterTypes.length And resolvedCall.parameterTypes[index] Then addressParameterType = resolvedCall.parameterTypes[index]
					resultArguments[index] = AddressOfExpression(resultArguments[index], TypeName(addressParameterType), SourceOf(boundArgument.syntax))
				End If
			Else
				Local parameter:TSemanticParameter = routine.parameters[index]
				If Not parameter Or Not parameter.optional Or Not parameter.defaultValue Then
					AddUnsupported("BMXC1180", TBccMessages.IrLoweringOmittedArgumentDefaultMissing(index), useSyntax)
					Return resultArguments
				End If
				Local defaultType:TSemanticType = parameter.semanticType
				If resolvedCall And index < resolvedCall.parameterTypes.length And resolvedCall.parameterTypes[index] Then defaultType = resolvedCall.parameterTypes[index]
				resultArguments[index] = LowerConstantDefault(parameter.defaultValue, defaultType, parameter.symbol, useSyntax)
			End If
			If Not resultArguments[index] Then Return resultArguments
		Next
		succeeded = True
		Return resultArguments
	End Method

	Method NormalizeGenericManagedConstructorDefaults(arguments:TCompilerIrExpression[], parameters:TCompilerIrParameter[])
		For Local index:Int = 0 Until Min(arguments.length, parameters.length)
			Local literal:TCompilerIrLiteral = TCompilerIrLiteral(arguments[index])
			If Not literal Or literal.text <> "0" Or Not parameters[index].isOptional Then Continue
			Local parameterType:String = parameters[index].semanticType.ToLower()
			If genericInterfacesByTypeName.Contains(parameterType) Or genericClassesByTypeName.Contains(parameterType) Then
				arguments[index] = ManagedDefault(parameters[index].semanticType, IR_MANAGED_REFERENCE_OBJECT, literal.source)
			End If
		Next
	End Method

	Method LowerConstantDefault:TCompilerIrExpression(value:TConstantValue, semanticType:TSemanticType, parameterSymbol:TSymbol, useSyntax:TSyntaxNode)
		Local source:TCompilerSourceLocation = SourceForSymbol(parameterSymbol)
		If parameterSymbol And parameterSymbol.originPath.length Then source.path = parameterSymbol.originPath
		If Not source.path.length Then source = SourceOf(useSyntax)
		Select value.kind
			Case CONSTANT_VALUE_INTEGER, CONSTANT_VALUE_FLOAT
				Local literal:TCompilerIrLiteral = New TCompilerIrLiteral
				literal.kind = IR_EXPRESSION_LITERAL
				literal.semanticType = TypeName(semanticType)
				literal.source = source
				literal.text = value.DisplayValue()
				Return literal
			Case CONSTANT_VALUE_STRING
				Local literal:TCompilerIrLiteral = New TCompilerIrLiteral
				literal.kind = IR_EXPRESSION_LITERAL
				literal.semanticType = TypeName(semanticType)
				literal.source = source
				literal.text = value.DisplayValue()
				literal.stringLiteralId = RegisterStringValue(value.stringValue, source).literalId
				Return literal
			Case CONSTANT_VALUE_NULL
				Local callableType:TCallableSemanticType = TCallableSemanticType(semanticType)
				If callableType Then Return CallableDefault(callableType, source)
				If TClosureSemanticType(semanticType) Then Return ManagedDefault(TypeName(semanticType), IR_MANAGED_REFERENCE_CLOSURE, source)
				If IsStringType(semanticType) Then Return ManagedDefault(TypeName(semanticType), IR_MANAGED_REFERENCE_STRING, source)
				If IsArrayType(semanticType) Then Return ManagedDefault(TypeName(semanticType), IR_MANAGED_REFERENCE_ARRAY, source)
				If IsExternInterfaceType(semanticType) Then Return ScalarDefault(TypeName(semanticType), source)
				If IsObjectReferenceType(semanticType) Then Return ManagedDefault(TypeName(semanticType), IR_MANAGED_REFERENCE_OBJECT, source)
				Return ScalarDefault(TypeName(semanticType), source)
			Case CONSTANT_VALUE_CALLABLE
				Local callableType:TCallableSemanticType = TCallableSemanticType(semanticType)
				If Not callableType Or Not IsSupportedCallableType(callableType) Or Not value.callableSymbol Then
					AddUnsupported("BMXC1181", TBccMessages.IrLoweringCallableDefaultOutsideFunctionPointerSlice(), useSyntax)
					Return Null
				End If
				Local callableReference:TCompilerIrCallableReference = CallableReferenceForSymbol(value.callableSymbol, callableType, source, useSyntax)
				If callableReference Then Return callableReference
				AddUnsupported("BMXC1181", TBccMessages.IrLoweringCallableDefaultTargetUnsupported(), useSyntax)
				Return Null
		End Select
		Return Null
	End Method

	Function DebugConstantText:String(value:TConstantValue)
		If Not value Then Return ""
		If value.kind = CONSTANT_VALUE_STRING Then Return value.stringValue
		Return value.DisplayValue()
	End Function

	Method LowerCallableReference:TCompilerIrExpression(bound:TBoundRoutineReferenceExpression)
		If Not bound Or Not bound.routine Then
			AddUnsupported("BMXC1183", TBccMessages.IrLoweringCallableReferenceRoutineMissing(), bound.syntax)
			Return Null
		End If
		Local closureType:TClosureSemanticType = TClosureSemanticType(bound.semanticType)
		If bound.receiver Or closureType Then Return LowerBoundMethodReference(bound, closureType)
		Local callableType:TCallableSemanticType = TCallableSemanticType(bound.semanticType)
		If Not IsSupportedCallableType(callableType) Or IsInstanceMethodSymbol(bound.routine) Then
			AddUnsupported("BMXC1183", TBccMessages.IrLoweringCallableReferenceRequiresCompatibleFreeRoutine(), bound.syntax)
			Return Null
		End If
		Local resultReference:TCompilerIrCallableReference = CallableReferenceForSymbol(bound.routine, callableType, SourceOf(bound.syntax), bound.syntax, bound.staticReceiverType, bound.typeArguments)
		If resultReference Then Return resultReference
		AddUnsupported("BMXC1183", TBccMessages.IrLoweringCallableReferenceTargetIdentityMissing(), bound.syntax)
		Return Null
	End Method

	Method LowerBoundMethodReference:TCompilerIrExpression(bound:TBoundRoutineReferenceExpression, closureType:TClosureSemanticType)
		If Not bound Or Not bound.routine Or Not bound.receiver Or Not closureType Or Not IsSupportedClosureType(closureType) Then
			AddUnsupported("BMXC1250", TBccMessages.IrLoweringBoundMethodReferenceRequiresClosureSignatureAndObjectReceiver(), bound.syntax)
			Return Null
		End If
		Local receiverType:TNamedSemanticType = TNamedSemanticType(bound.receiver.semanticType)
		If Not receiverType Or Not receiverType.symbol Or (receiverType.symbol.kind <> SYMBOL_TYPE And receiverType.symbol.kind <> SYMBOL_INTERFACE) Then
			AddUnsupported("BMXC1250", TBccMessages.IrLoweringBoundMethodReferenceStructReceiverUnsupported(), bound.syntax)
			Return Null
		End If
		If bound.routine.genericArity Then
			AddUnsupported("BMXC1250", TBccMessages.IrLoweringBoundGenericMethodReferenceRequiresAdapter(), bound.syntax)
			Return Null
		End If

		Local callableType:TCallableSemanticType = closureType.signature
		Local source:TCompilerSourceLocation = SourceOf(bound.syntax)
		Local environment:TCompilerIrExpression = LowerExpression(bound.receiver)
		If Not environment Then Return Null

		Local adapter:TCompilerIrFunction = New TCompilerIrFunction
		adapter.functionId = "fn" + nextFunctionId
		nextFunctionId :+ 1
		adapter.name = "$bound_method_" + bound.routine.name + "_" + adapter.functionId
		adapter.debugName = adapter.name
		' The closure carries the adapter's address. Other units never name it.
		adapter.hasInternalLinkage = True
		adapter.returnType = TypeName(callableType.returnType)
		adapter.source = source
		' The adapter is hidden from source-level stepping, but debug builds must
		' retain the ordinary receiver Null check before reading its virtual slot.
		If options Then adapter.debugInstrumentation = options.debugInstrumentation
		adapter.suppressDebugInfo = True
		adapter.isClosureInvoke = True
		adapter.body = New TCompilerIrBlock
		adapter.body.source = source

		Local environmentParameter:TCompilerIrParameter = New TCompilerIrParameter
		environmentParameter.symbolId = adapter.functionId + "_environment"
		environmentParameter.name = "environment"
		environmentParameter.semanticType = "Object"
		adapter.parameters = [environmentParameter]
		Local callableParameters:TCompilerIrParameter[] = CallableParameters(callableType)
		Local arguments:TCompilerIrExpression[] = New TCompilerIrExpression[callableParameters.length]
		For Local index:Int = 0 Until callableParameters.length
			Local parameter:TCompilerIrParameter = callableParameters[index]
			parameter.symbolId = adapter.functionId + "_p" + index
			adapter.parameters :+ [parameter]
			arguments[index] = FusionSymbol(parameter.symbolId, parameter.name, parameter.semanticType, source)
		Next

		Local erasedReceiver:TCompilerIrSymbolReference = FusionSymbol(environmentParameter.symbolId, environmentParameter.name, "Object", source)
		Local receiver:TCompilerIrConversion = New TCompilerIrConversion
		receiver.kind = IR_EXPRESSION_CONVERSION
		receiver.semanticType = TypeName(bound.receiver.semanticType)
		receiver.source = source
		receiver.conversionKind = CONVERSION_REFERENCE
		receiver.implicitConversion = True
		receiver.operand = erasedReceiver
		Local resolved:TResolvedCall = New TResolvedCall
		resolved.routine = bound.routine
		resolved.parameterTypes = callableType.parameterTypes
		resolved.returnType = callableType.returnType
		resolved.omittedArguments = New Int[callableType.parameterTypes.length]
		Local invocation:TCompilerIrExpression = LowerReceiverMethodCall(resolved, receiver, bound.receiver.semanticType, arguments, bound.syntax)
		If Not invocation Then Return Null
		If IsVoidType(callableType.returnType) Then
			adapter.body.statements = [FusionExpressionStatement(invocation, source)]
		Else
			adapter.body.statements = [FusionReturn(invocation, source)]
		End If
		result.functions :+ [adapter]

		Local literal:TCompilerIrClosureLiteral = New TCompilerIrClosureLiteral
		literal.kind = IR_EXPRESSION_CLOSURE_LITERAL
		literal.semanticType = TypeName(closureType)
		literal.source = source
		literal.literalId = adapter.functionId
		literal.functionId = adapter.functionId
		literal.returnType = adapter.returnType
		literal.parameters = callableParameters
		literal.environment = environment
		result.closureLiterals :+ [literal]
		Return literal
	End Method

	Method LowerFunctionLiteral:TCompilerIrExpression(bound:TBoundFunctionLiteralExpression)
		If Not bound Or Not bound.routine Then
			AddUnsupported("BMXC1241", TBccMessages.IrLoweringFunctionLiteralRoutineMissing(), bound.syntax)
			Return Null
		End If
		Local callableType:TCallableSemanticType = TCallableSemanticType(bound.semanticType)
		Local closureType:TClosureSemanticType = TClosureSemanticType(bound.semanticType)
		If closureType Then callableType = closureType.signature
		If Not IsSupportedCallableType(callableType) Then
			AddUnsupported("BMXC1242", TBccMessages.IrLoweringFunctionLiteralTargetUnsupported(), bound.syntax)
			Return Null
		End If
		Local reference:TCompilerIrCallableReference = CallableReferenceForSymbol(bound.routine, callableType, SourceOf(bound.syntax), bound.syntax)
		If Not reference Then
			AddUnsupported("BMXC1241", TBccMessages.IrLoweringFunctionLiteralTargetIdentityMissing(), bound.syntax)
			Return Null
		End If
		If closureType Then
			Local literal:TCompilerIrClosureLiteral = New TCompilerIrClosureLiteral
			literal.kind = IR_EXPRESSION_CLOSURE_LITERAL
			literal.semanticType = TypeName(closureType)
			literal.source = SourceOf(bound.syntax)
			literal.literalId = reference.functionId
			literal.functionId = reference.functionId
			literal.abiName = reference.abiName
			literal.returnType = reference.returnType
			literal.parameters = reference.parameters
			Local capturePlan:TCompilerClosureCapturePlan = TCompilerClosureCapturePlan(closureCapturePlansByLiteral.ValueForKey(bound.routine))
			If capturePlan Then
				literal.environment = CaptureEnvironmentReference(capturePlan, literal.source)
				If Not literal.environment Then
					AddUnsupported("BMXC1249", TBccMessages.IrLoweringCapturingClosureSynthesizedEnvironmentMissing(), bound.syntax)
					Return Null
				End If
			End If
			result.closureLiterals :+ [literal]
			Local closureRoutine:TCompilerIrFunction = TCompilerIrFunction(functionsBySymbol.ValueForKey(bound.routine))
			If closureRoutine Then closureRoutine.isClosureInvoke = True
			Return literal
		End If
		reference.isFunctionLiteral = True
		Return reference
	End Method

	Method CallableReferenceForSymbol:TCompilerIrCallableReference(routine:TSymbol, callableType:TCallableSemanticType, source:TCompilerSourceLocation, useSyntax:TSyntaxNode, staticReceiverType:TSemanticType = Null, typeArguments:TSemanticType[] = Null)
		If Not routine Or Not IsSupportedCallableType(callableType) Or IsInstanceMethodSymbol(routine) Then Return Null
		Local resultReference:TCompilerIrCallableReference = New TCompilerIrCallableReference
		resultReference.kind = IR_EXPRESSION_CALLABLE_REFERENCE
		resultReference.semanticType = TypeName(callableType)
		resultReference.source = source
		resultReference.functionName = routine.name
		resultReference.returnType = TypeName(callableType.returnType)
		resultReference.parameters = CallableParameters(callableType)
		resultReference.callingConvention = callableType.callingConvention
		Local sourceFunction:TCompilerIrFunction = TCompilerIrFunction(functionsBySymbol.ValueForKey(routine))
		If sourceFunction And Not sourceFunction.isMethod Then
			resultReference.functionId = sourceFunction.functionId
			resultReference.abiName = sourceFunction.abiName
			Return resultReference
		End If
		If routine.genericArity > 0 And typeArguments And typeArguments.length = routine.genericArity Then
			Local genericFunction:TCompilerIrExternalFunction = GenericRoutineFunctionForBinding(routine, typeArguments, staticReceiverType)
			If genericFunction Then
				resultReference.functionId = genericFunction.functionId
				resultReference.functionName = genericFunction.sourceName
				resultReference.abiName = genericFunction.abiName
				resultReference.isExternal = True
				Return resultReference
			End If
		End If
		If staticReceiverType Then
			Local importedClass:TCompilerIrImportedClass = ImportedClassForType(staticReceiverType)
			If importedClass And importedClass.isGenericSpecialization Then
				Local importedMethod:TCompilerIrImportedMethod = GenericImportedTypeFunctionForCallable(importedClass, routine, callableType)
				If importedMethod Then
					resultReference.functionId = importedMethod.methodId
					resultReference.functionName = importedMethod.name
					resultReference.abiName = importedMethod.abiName
					resultReference.isExternal = True
					Return resultReference
				End If
			End If
		End If
		Local externalFunction:TCompilerIrExternalFunction = ExternalFunction(routine, useSyntax)
		If externalFunction Then
			resultReference.functionId = externalFunction.functionId
			resultReference.functionName = externalFunction.sourceName
			resultReference.abiName = externalFunction.abiName
			resultReference.isExternal = True
			Return resultReference
		End If
		Return Null
	End Method

	Method GenericImportedTypeFunctionForCallable:TCompilerIrImportedMethod(importedClass:TCompilerIrImportedClass, routine:TSymbol, callableType:TCallableSemanticType)
		If Not importedClass Or Not routine Or Not callableType Then Return Null
		Local match:TCompilerIrImportedMethod
		Local matchCount:Int
		For Local importedMethod:TCompilerIrImportedMethod = EachIn importedClass.methods
			If Not importedMethod.isTypeFunction Or importedMethod.name.ToLower() <> routine.name.ToLower() Then Continue
			If Not GenericIrSemanticTypeMatches(importedMethod.returnType, callableType.returnType) Or importedMethod.parameters.length <> callableType.parameterTypes.length Then Continue
			Local matches:Int = True
			For Local index:Int = 0 Until importedMethod.parameters.length
				If Not GenericImportedParameterShapeMatches(importedMethod.parameters[index], callableType.parameterTypes[index]) Then matches = False; Exit
				Local mode:Int = PARAMETER_PASS_VALUE
				If index < callableType.parameterModes.length Then mode = callableType.parameterModes[index]
				If importedMethod.parameters[index].passingMode <> mode Then matches = False; Exit
			Next
			If matches Then match = importedMethod; matchCount :+ 1
		Next
		If matchCount = 1 Then Return match
		Return Null
	End Method

	Method GenericImportedStructRoutine:TCompilerIrImportedStructRoutine(importedStruct:TCompilerIrImportedStruct, symbol:TSymbol, resolvedCall:TResolvedCall = Null)
		If Not importedStruct Then Return Null
		If Not symbol Then Return Null
		Local arityMatch:TCompilerIrImportedStructRoutine
		Local arityMatchCount:Int
		For Local routine:TCompilerIrImportedStructRoutine = EachIn importedStruct.routines
			If routine.name.ToLower() <> symbol.name.ToLower() Then Continue
			If routine.isMethod <> IsInstanceMethodSymbol(symbol) Then Continue
			Local parameterCount:Int = symbol.parameters.length
			If resolvedCall Then parameterCount = resolvedCall.parameterTypes.length
			If routine.parameters.length <> parameterCount Then Continue
			If Not resolvedCall Then Return routine
			arityMatch = routine
			arityMatchCount :+ 1
			Local matches:Int = True
			For Local index:Int = 0 Until routine.parameters.length
				If Not GenericImportedParameterShapeMatches(routine.parameters[index], resolvedCall.parameterTypes[index]) Then matches = False
				If index < resolvedCall.routine.parameters.length And routine.parameters[index].passingMode <> resolvedCall.routine.parameters[index].passingMode Then matches = False
			Next
			If matches Then Return routine
		Next
		If arityMatchCount = 1 Then Return arityMatch
		Return Null
	End Method

	Method ManagedTruth:TCompilerIrManagedTruth(bound:TBoundExpression, negate:Int, syntax:TSyntaxNode, managedKind:Int = IR_MANAGED_REFERENCE_STRING)
		Local truth:TCompilerIrManagedTruth = New TCompilerIrManagedTruth
		truth.kind = IR_EXPRESSION_MANAGED_TRUTH
		truth.semanticType = "Int"
		truth.source = SourceOf(syntax)
		truth.operand = LowerExpression(bound)
		truth.managedKind = managedKind
		truth.negate = negate
		Return truth
	End Method

	Method ScalarDefault:TCompilerIrLiteral(semanticType:String, source:TCompilerSourceLocation)
		Local value:TCompilerIrLiteral = New TCompilerIrLiteral
		value.kind = IR_EXPRESSION_LITERAL
		value.semanticType = semanticType
		value.source = source
		value.text = "0"
		Return value
	End Method

	Method StructTruth:TCompilerIrLiteral(negate:Int, syntax:TSyntaxNode)
		Local value:TCompilerIrLiteral = ScalarDefault("Int", SourceOf(syntax))
		If Not negate Then value.text = "1"
		Return value
	End Method

	Method EnumDefault:TCompilerIrLiteral(semanticType:TSemanticType, source:TCompilerSourceLocation)
		Local irEnum:TCompilerIrEnum = EnumForType(semanticType)
		Local value:TCompilerIrLiteral = ScalarDefault(TypeName(semanticType), source)
		If irEnum And Not irEnum.isFlags And irEnum.values.length Then value.text = irEnum.values[0].integerValue
		Return value
	End Method

	Method StructDefault:TCompilerIrStructNew(semanticType:TSemanticType, source:TCompilerSourceLocation, syntax:TSyntaxNode)
		Local value:TCompilerIrStructNew = New TCompilerIrStructNew
		value.kind = IR_EXPRESSION_STRUCT_NEW
		value.semanticType = TypeName(semanticType)
		value.source = source
		Local irStruct:TCompilerIrStruct = StructForType(semanticType)
		If irStruct Then
			value.structId = irStruct.structId
			If Not irStruct.constructorFunctionIds.length Then Return value
			For Local functionId:String = EachIn irStruct.constructorFunctionIds
				Local constructor:TCompilerIrFunction = FunctionById(functionId)
				If constructor And FunctionHasNoParameters(constructor) Then
					value.constructorFunctionId = functionId
					Return value
				End If
			Next
			' Structs always retain their implicit value-default construction,
			' independently of user-declared parameterized New overloads.
			Return value
		End If
		Local importedStruct:TCompilerIrImportedStruct = ImportedStructForType(semanticType)
		If importedStruct Then
			value.importedStructId = importedStruct.importedStructId
			For Local routine:TCompilerIrImportedStructRoutine = EachIn importedStruct.routines
				If routine.isConstructor And Not routine.parameters.length Then
					value.importedConstructorId = routine.routineId
					Return value
				End If
			Next
			AddUnsupported("BMXC1202", TBccMessages.IrLoweringImportedStructDefaultConstructorMissing(value.semanticType), syntax)
		End If
		Return Null
	End Method

	Method FunctionHasNoParameters:Int(routine:TCompilerIrFunction)
		If Not routine Then Return False
		' Global initialization is lowered before routine parameter IR is
		' populated. Consult the bound symbol shape so a parameterized Struct
		' constructor is not mistaken for a zero-argument default constructor.
		For Local symbol:TSymbol = EachIn routineSymbols
			If TCompilerIrFunction(functionsBySymbol.ValueForKey(symbol)) = routine Then Return symbol.parameters.length = 0
		Next
		Return routine.parameters.length = 0
	End Method

	Method LowerStringOperand:TCompilerIrExpression(bound:TBoundExpression)
		If IsNullType(bound.semanticType) Then Return ManagedDefault("String", IR_MANAGED_REFERENCE_STRING, SourceOf(bound.syntax))
		Local operand:TCompilerIrExpression = LowerExpression(bound)
		If IsStringType(bound.semanticType) Then Return operand
		Local stringEnum:TCompilerIrEnum = EnumForType(bound.semanticType)
		If stringEnum Then
			Local enumToString:TCompilerIrEnumIntrinsic = New TCompilerIrEnumIntrinsic
			enumToString.kind = IR_EXPRESSION_ENUM_INTRINSIC
			enumToString.semanticType = "String"
			enumToString.source = SourceOf(bound.syntax)
			enumToString.intrinsicKind = IR_ENUM_INTRINSIC_TO_STRING
			enumToString.enumId = stringEnum.enumId
			enumToString.receiver = operand
			Return enumToString
		End If
		Local conversion:TCompilerIrConversion = New TCompilerIrConversion
		conversion.kind = IR_EXPRESSION_CONVERSION
		conversion.semanticType = "String"
		conversion.source = SourceOf(bound.syntax)
		conversion.conversionKind = CONVERSION_NUMERIC_TO_STRING
		conversion.implicitConversion = True
		conversion.operand = operand
		Return conversion
	End Method

	Method LowerArrayToPointer:TCompilerIrExpression(bound:TBoundExpression, pointerType:TSemanticType)
		Local conversion:TCompilerIrConversion = New TCompilerIrConversion
		conversion.kind = IR_EXPRESSION_CONVERSION
		conversion.semanticType = TypeName(pointerType)
		conversion.source = SourceOf(bound.syntax)
		conversion.conversionKind = CONVERSION_ARRAY_TO_POINTER
		conversion.implicitConversion = True
		conversion.arrayToPointerUsesHeapStorage = TArraySemanticType(bound.semanticType) <> Null
		conversion.operand = LowerExpression(bound)
		Return conversion
	End Method

	Function IsComparisonOperator:Int(operatorText:String)
		Select operatorText
			Case "=", "<>", "<", "<=", ">", ">=" Return True
		End Select
		Return False
	End Function

	Method InitializeExpression(expression:TCompilerIrExpression, kind:Int, bound:TBoundExpression)
		expression.kind = kind
		expression.semanticType = TypeName(bound.semanticType)
		expression.source = SourceOf(bound.syntax)
	End Method

	Method GenericRoutineFunction:TCompilerIrExternalFunction(call:TBoundCallExpression)
		If Not call Or Not call.resolvedCall Or Not call.resolvedCall.routine Or Not genericPlan Then Return Null
		Local resolved:TResolvedCall = call.resolvedCall
		Local receiverType:TSemanticType = call.staticReceiverType
		If call.receiver Then receiverType = call.receiver.semanticType
		Return GenericRoutineFunctionForBinding(resolved.routine, resolved.typeArguments, receiverType)
	End Method

	Method GenericRoutineFunctionForBinding:TCompilerIrExternalFunction(routine:TSymbol, typeArguments:TSemanticType[], receiverType:TSemanticType)
		If Not routine Or Not genericPlan Then Return Null
		Local signatureKey:String = TCompilerGenericTemplateBuilder.SymbolRoutineSignatureKey(analysis.model, routine)
		If routine.genericTemplateArtifact And routine.genericTemplateArtifact.identity Then signatureKey = routine.genericTemplateArtifact.identity.signatureKey
		For Local unit:TCompilerGenericUnit = EachIn genericPlan.units
			If Not unit Or Not unit.ir Or Not unit.ir.isRoutine Then Continue
			Local identity:TGenericTemplateIdentity = unit.specialization.artifact.identity
			If routine.genericTemplateArtifact Then
				If unit.specialization.artifact <> routine.genericTemplateArtifact Then Continue
			Else If identity.qualifiedName.ToLower() <> routine.QualifiedName().ToLower() And identity.qualifiedName.ToLower() <> routine.name.ToLower() Then
				Continue
			End If
			If identity.moduleName.length And routine.originModule.length And identity.moduleName.ToLower() <> routine.originModule.ToLower() Then
				' Quoted application source units retain their source-unit spelling as
				' symbol provenance, while their canonical template identity belongs to
				' the synthetic application module. The attached artifact is the
				' authoritative bridge between those two names.
				If Not routine.genericTemplateArtifact Or unit.specialization.artifact <> routine.genericTemplateArtifact Then Continue
			End If
			If signatureKey.length And identity.signatureKey.ToLower() <> signatureKey.ToLower() Then Continue
			If unit.specialization.key.typeArguments.length <> typeArguments.length Then Continue
			Local matches:Int = True
			For Local index:Int = 0 Until typeArguments.length
				If unit.specialization.key.typeArguments[index].CanonicalName().ToLower() <> CanonicalSemanticTypeName(typeArguments[index]) Then matches = False; Exit
			Next
			If matches And unit.specialization.artifact.isMethod Then
				Local receiver:TNamedSemanticType
				Local methodOwner:TSymbol
				If routine.containingScope Then methodOwner = routine.containingScope.owner
				If receiverType Then receiver = TCompilerGenericInheritance.ConstructedOwnerType(receiverType, methodOwner, analysis.model)
				If Not receiver Or receiver.typeArguments.length <> unit.specialization.key.containingTypeArguments.length Then matches = False
				If matches Then
					For Local index:Int = 0 Until receiver.typeArguments.length
						If unit.specialization.key.containingTypeArguments[index].CanonicalName().ToLower() <> CanonicalSemanticTypeName(receiver.typeArguments[index]) Then matches = False; Exit
					Next
				End If
			End If
			If matches Then Return TCompilerIrExternalFunction(genericFunctionsBySpecialization.ValueForKey(unit.specialization))
		Next
		Return Null
	End Method

	Method SymbolId:String(symbol:TSymbol)
		If Not symbol Then Return ""
		Return String(symbolsById.ValueForKey(symbol))
	End Method

	Method IsSupportedStaticArrayEachInConversion:Int(elementType:TSemanticType, variableType:TSemanticType)
		If IsNumericType(elementType) Then Return IsNumericType(variableType)
		If TGenericRoutineInference.SameType(elementType, variableType) Then Return True
		Local elementStruct:TCompilerIrStruct = StructForType(elementType)
		Local variableStruct:TCompilerIrStruct = StructForType(variableType)
		If elementStruct Or variableStruct Then Return elementStruct And variableStruct And elementStruct.structId = variableStruct.structId
		Local elementImported:TCompilerIrImportedStruct = ImportedStructForType(elementType)
		Local variableImported:TCompilerIrImportedStruct = ImportedStructForType(variableType)
		Return elementImported And variableImported And elementImported.importedStructId = variableImported.importedStructId
	End Method

	Function StaticArrayTypeOf:TStaticArraySemanticType(expression:TBoundExpression)
		If Not expression Then Return Null
		Local result:TStaticArraySemanticType = TStaticArraySemanticType(expression.semanticType)
		Local symbolExpression:TBoundSymbolExpression = TBoundSymbolExpression(expression)
		If symbolExpression And symbolExpression.symbol Then
			Local declared:TStaticArraySemanticType = TStaticArraySemanticType(symbolExpression.symbol.declaredType)
			If declared And (Not result Or declared.length > result.length) Then result = declared
		End If
		Local memberExpression:TBoundMemberExpression = TBoundMemberExpression(expression)
		If memberExpression And memberExpression.access And memberExpression.access.member Then
			Local declared:TStaticArraySemanticType = TStaticArraySemanticType(memberExpression.access.member.declaredType)
			If declared And (Not result Or declared.length > result.length) Then result = declared
		End If
		Return result
	End Function

	Function CallableTypeOf:TCallableSemanticType(expression:TBoundExpression)
		If Not expression Then Return Null
		Local result:TCallableSemanticType = TCallableSemanticType(expression.semanticType)
		Local symbolExpression:TBoundSymbolExpression = TBoundSymbolExpression(expression)
		If Not result And symbolExpression And symbolExpression.symbol Then
			Local declared:TCallableSemanticType = TCallableSemanticType(symbolExpression.symbol.declaredType)
			If declared Then result = declared
		End If
		Local memberExpression:TBoundMemberExpression = TBoundMemberExpression(expression)
		If Not result And memberExpression And memberExpression.access And memberExpression.access.member Then
			Local declared:TCallableSemanticType = TCallableSemanticType(memberExpression.access.member.declaredType)
			If declared Then result = declared
		End If
		Return result
	End Function

	Function ClosureTypeOf:TClosureSemanticType(expression:TBoundExpression)
		If Not expression Then Return Null
		Local result:TClosureSemanticType = TClosureSemanticType(expression.semanticType)
		Local symbolExpression:TBoundSymbolExpression = TBoundSymbolExpression(expression)
		If Not result And symbolExpression And symbolExpression.symbol Then
			Local declared:TClosureSemanticType = TClosureSemanticType(symbolExpression.symbol.declaredType)
			If declared Then result = declared
		End If
		Local memberExpression:TBoundMemberExpression = TBoundMemberExpression(expression)
		If Not result And memberExpression And memberExpression.access And memberExpression.access.member Then
			Local declared:TClosureSemanticType = TClosureSemanticType(memberExpression.access.member.declaredType)
			If declared Then result = declared
		End If
		Return result
	End Function

	Method TemporaryIrReference:TCompilerIrSymbolReference(identifier:String, semanticType:String, name:String, syntax:TSyntaxNode)
		Local result:TCompilerIrSymbolReference = New TCompilerIrSymbolReference
		result.kind = IR_EXPRESSION_SYMBOL
		result.source = SourceOf(syntax)
		result.semanticType = semanticType
		result.symbolId = identifier
		result.name = name
		Return result
	End Method

	Method LowerEachInMethodCall:TCompilerIrExpression(resolved:TResolvedCall, receiver:TCompilerIrExpression, receiverType:TSemanticType, syntax:TSyntaxNode)
		If Not resolved Or Not resolved.routine Then
			AddUnsupported("BMXC1020", TBccMessages.IrLoweringObjectEnumeratorEachInProtocolOperationMissing(), syntax)
			Return Null
		End If
		Local protocolArguments:TCompilerIrExpression[] = New TCompilerIrExpression[resolved.routine.parameters.length]
		For Local parameterIndex:Int = 0 Until resolved.routine.parameters.length
			Local protocolParameter:TSemanticParameter = resolved.routine.parameters[parameterIndex]
			If Not protocolParameter.optional Or Not protocolParameter.defaultValue Then
				AddUnsupported("BMXC1020", TBccMessages.IrLoweringEachInProtocolMethodRequiresNonDefaultArgument(resolved.routine.name), syntax)
				Return Null
			End If
			Local protocolParameterType:TSemanticType = protocolParameter.semanticType
			If parameterIndex < resolved.parameterTypes.length And resolved.parameterTypes[parameterIndex] Then protocolParameterType = resolved.parameterTypes[parameterIndex]
			protocolArguments[parameterIndex] = LowerConstantDefault(protocolParameter.defaultValue, protocolParameterType, protocolParameter.symbol, syntax)
			If Not protocolArguments[parameterIndex] Then Return Null
		Next
		Return LowerReceiverMethodCall(resolved, receiver, receiverType, protocolArguments, syntax)
	End Method

	Method LowerReceiverMethodCall:TCompilerIrExpression(resolved:TResolvedCall, receiver:TCompilerIrExpression, receiverType:TSemanticType, arguments:TCompilerIrExpression[], syntax:TSyntaxNode)
		Local receiverInterface:TCompilerIrInterface = InterfaceForType(receiverType)
		If receiverInterface Then
			Local methodMap:TMap = TMap(interfaceMethodsByInterface.ValueForKey(receiverInterface))
			Local interfaceMethod:TCompilerIrInterfaceMethod
			If methodMap Then interfaceMethod = TCompilerIrInterfaceMethod(methodMap.ValueForKey(resolved.routine))
			If Not interfaceMethod Then interfaceMethod = GenericInterfaceMethodForCall(receiverInterface, resolved)
			If Not interfaceMethod Then
				AddUnsupported("BMXC1020", TBccMessages.IrLoweringInterfaceInstanceMethodDispatchSlotMissing(), syntax)
				Return Null
			End If
			Local interfaceCall:TCompilerIrCall = New TCompilerIrCall
			interfaceCall.kind = IR_EXPRESSION_CALL
			interfaceCall.source = SourceOf(syntax)
			interfaceCall.semanticType = TypeName(resolved.returnType)
			interfaceCall.functionId = receiverInterface.interfaceId + "." + interfaceMethod.slotId
			interfaceCall.functionName = interfaceMethod.name
			interfaceCall.dispatchKind = IR_CALL_DISPATCH_INTERFACE
			interfaceCall.receiver = receiver
			interfaceCall.interfaceId = receiverInterface.interfaceId
			interfaceCall.interfaceSlotId = interfaceMethod.slotId
			interfaceCall.arguments = arguments
			Return interfaceCall
		End If
		Local importedReceiver:TCompilerIrImportedClass = ImportedClassForType(receiverType)
		If importedReceiver Then
			Local protocolMethod:TCompilerIrImportedMethod
			If importedReceiver.isGenericSpecialization Then
				protocolMethod = GenericImportedMethodForCall(importedReceiver, resolved)
			Else
				protocolMethod = ImportedMethod(resolved.routine, syntax)
			End If
			If Not protocolMethod Then
				AddUnsupported("BMXC1020", TBccMessages.IrLoweringImportedTypeInstanceMethodClassSlotMissing(), syntax)
				Return Null
			End If
			Local importedCall:TCompilerIrCall = New TCompilerIrCall
			importedCall.kind = IR_EXPRESSION_CALL
			importedCall.source = SourceOf(syntax)
			importedCall.semanticType = TypeName(resolved.returnType)
			importedCall.functionId = protocolMethod.methodId
			importedCall.functionName = protocolMethod.name
			importedCall.dispatchKind = IR_CALL_DISPATCH_IMPORTED_VIRTUAL
			importedCall.receiver = receiver
			importedCall.classId = importedReceiver.importedClassId
			importedCall.classSlotId = protocolMethod.methodId
			importedCall.arguments = arguments
			Return importedCall
		End If
		Local sourceReceiver:TCompilerIrClass = ClassForType(receiverType)
		Local inheritedImportedMethod:TCompilerIrImportedMethod = ImportedMethod(resolved.routine, syntax)
		If sourceReceiver And inheritedImportedMethod Then
			Local inheritedSlot:TCompilerIrClassFunctionSlot = SourceClassImportedSlot(sourceReceiver, inheritedImportedMethod)
			If Not inheritedSlot Then
				AddUnsupported("BMXC1020", TBccMessages.IrLoweringInheritedImportedInstanceMethodSourceSlotMissing(), syntax)
				Return Null
			End If
			Local inheritedCall:TCompilerIrCall = New TCompilerIrCall
			inheritedCall.kind = IR_EXPRESSION_CALL
			inheritedCall.source = SourceOf(syntax)
			inheritedCall.semanticType = TypeName(resolved.returnType)
			inheritedCall.functionId = inheritedImportedMethod.methodId
			inheritedCall.functionName = inheritedImportedMethod.name
			inheritedCall.dispatchKind = IR_CALL_DISPATCH_VIRTUAL
			inheritedCall.receiver = receiver
			inheritedCall.classId = sourceReceiver.classId
			inheritedCall.classSlotId = inheritedSlot.slotId
			inheritedCall.arguments = arguments
			Return inheritedCall
		End If
		Local target:TCompilerIrFunction = TCompilerIrFunction(functionsBySymbol.ValueForKey(resolved.routine))
		If Not target Or Not target.isMethod Then
			AddUnsupported("BMXC1020", TBccMessages.IrLoweringInstanceOperationRequiresLoweredSourceMethod(), syntax)
			Return Null
		End If
		Local receiverClass:TCompilerIrClass = ClassForType(receiverType)
		If Not receiverClass Then
			AddUnsupported("BMXC1020", TBccMessages.IrLoweringInstanceMethodReceiverSourceClassMissing(), syntax)
			Return Null
		End If
		Local result:TCompilerIrCall = New TCompilerIrCall
		result.kind = IR_EXPRESSION_CALL
		result.source = SourceOf(syntax)
		result.semanticType = TypeName(resolved.returnType)
		result.functionId = target.functionId
		result.functionName = target.name
		result.dispatchKind = IR_CALL_DISPATCH_VIRTUAL
		result.receiver = receiver
		result.classId = receiverClass.classId
		result.classSlotId = target.classSlotId
		result.objectSlotKind = target.objectSlotKind
		result.arguments = arguments
		Return result
	End Method

	Method IsLoweredEachInReceiver:Int(semanticType:TSemanticType)
		If ClassForType(semanticType) Then Return True
		If ImportedClassForType(semanticType) Then Return True
		Return InterfaceForType(semanticType) <> Null
	End Method
End Type
