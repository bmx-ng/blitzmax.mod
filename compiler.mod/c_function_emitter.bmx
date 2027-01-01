' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "c_expression_emitter.bmx"

Type TCompilerCFunctionEmitter Extends TCompilerCExpressionEmitter Abstract
	Method LpModuleDependencies:TCompilerIrDependency[](irModule:TCompilerIrModule)
		Local dependencies:TCompilerIrDependency[] = New TCompilerIrDependency[0]
		If Not irModule Or Not irModule.initializationPlan Then Return dependencies
		For Local dependency:TCompilerIrDependency = EachIn irModule.initializationPlan.dependencies
			Select dependency.logicalName
				Case "esp32.lp", "esp32.lp.sync", "embedded.hardware.gpio", "embedded.hardware.i2c", "embedded.hardware.uart", "embedded.hardware.adc", "embedded.hardware.spi"
					' These modules provide native declarations only in LP mode.
					Continue
			End Select
			dependencies :+ [dependency]
		Next
		Return dependencies
	End Method

	Method EmitEmbeddedIncbinRegistration:String(indent:String)
		If Not EmbeddedStringTypes() Or Not currentModule Then Return ""
		Local result:String
		For Local resource:TCompilerIrIncbin = EachIn currentModule.incbins
			result :+ indent + "bbIncbinAdd(" + RuntimeStringPointer(resource.stringLiteralId) + ", &" + resource.dataSymbol + ", (int32_t)" + resource.sizeSymbol + ");~n"
		Next
		Return result
	End Method

	Method EmbeddedModuleUnit:Int()
		Return EmbeddedObjectTypes() And currentModule And currentModule.initializationPlan And currentModule.initializationPlan.unitKind = IR_UNIT_MODULE
	End Method

	Method EmbeddedArrayElementType:String(typeName:String)
		Local trimmed:String = typeName.Trim()
		Local openBracket:Int = trimmed.FindLast("[")
		If openBracket < 0 Then Return ""
		Return trimmed[..openBracket].Trim()
	End Method

	Method EmbeddedObjectFieldSupported:Int(typeName:String)
		Local normalized:String = typeName.Trim().ToLower()
		If EmbeddedArrayStorageType(typeName) Then Return EmbeddedArrayElementSupported(EmbeddedArrayElementType(typeName))
		If normalized = "string" Or EmbeddedArrayElementSupported(typeName) Then Return True
		If typeName.Trim().ToLower().EndsWith(" ptr") Then Return True
		If EmbeddedObjectStorageType(typeName) Then Return True
		Local irEnum:TCompilerIrEnum = TCompilerIrEnum(enumTypes.ValueForKey(typeName.Trim().ToLower()))
		If irEnum Then Return EmbeddedArrayElementSupported(irEnum.underlyingType)
		Local irStruct:TCompilerIrStruct = TCompilerIrStruct(structTypes.ValueForKey(typeName.Trim().ToLower()))
		If irStruct Then Return EmbeddedPlainStructSupported(irStruct)
		Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructTypes.ValueForKey(typeName.Trim().ToLower()))
		If importedStruct Then Return EmbeddedPlainImportedStructSupported(importedStruct)
		Return False
	End Method

	Method EmbeddedRootKind:String(typeName:String)
		If typeName.Trim().ToLower() = "__pico_exception" Then Return "BMX_EMBEDDED_ROOT_EXCEPTION"
		If typeName.Trim().ToLower() = "string" Then Return "BMX_EMBEDDED_ROOT_STRING"
		If EmbeddedArrayStorageType(typeName) Then Return "BMX_EMBEDDED_ROOT_ARRAY"
		Return "BMX_EMBEDDED_ROOT_OBJECT"
	End Method

	Method StaticArrayIndexCType:String()
		If EmbeddedArrayTypes() Or (currentModule And currentModule.targetPlatform = "esp32ulp") Then Return "uint32_t"
		Return "BBUINT"
	End Method

	Method EmbeddedRootSlotExpression:String(typeName:String, address:String)
		If EmbeddedManagedStructType(typeName) Then
			Local irStruct:TCompilerIrStruct = TCompilerIrStruct(structTypes.ValueForKey(typeName.Trim().ToLower()))
			If irStruct Then Return "{ (void *)(" + address + "), BMX_EMBEDDED_ROOT_STRUCT, &" + EmbeddedStructDescriptorName(irStruct) + " }"
			Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructTypes.ValueForKey(typeName.Trim().ToLower()))
			Return "{ (void *)(" + address + "), BMX_EMBEDDED_ROOT_STRUCT, &" + EmbeddedImportedStructDescriptorName(importedStruct) + " }"
		End If
		Return "{ (void *)(" + address + "), " + EmbeddedRootKind(typeName) + ", 0 }"
	End Method

	Method EmbeddedExpressionMaySafepoint:Int(expression:TCompilerIrExpression)
		If Not expression Then Return False
		If TCompilerIrLiteral(expression) Or TCompilerIrSymbolReference(expression) Or TCompilerIrCallableReference(expression) Or TCompilerIrCallableDefault(expression) Or TCompilerIrManagedDefault(expression) Then Return False
		Local addressOf:TCompilerIrAddressOf = TCompilerIrAddressOf(expression)
		If addressOf Then Return EmbeddedExpressionMaySafepoint(addressOf.operand)
		Local pointerTruth:TCompilerIrPointerTruth = TCompilerIrPointerTruth(expression)
		If pointerTruth Then Return EmbeddedExpressionMaySafepoint(pointerTruth.operand)
		Local pointerBinary:TCompilerIrPointerBinary = TCompilerIrPointerBinary(expression)
		If pointerBinary Then Return EmbeddedExpressionMaySafepoint(pointerBinary.left) Or EmbeddedExpressionMaySafepoint(pointerBinary.right)
		Local unary:TCompilerIrUnary = TCompilerIrUnary(expression)
		If unary Then Return EmbeddedExpressionMaySafepoint(unary.operand)
		Local binary:TCompilerIrBinary = TCompilerIrBinary(expression)
		If binary Then Return EmbeddedExpressionMaySafepoint(binary.left) Or EmbeddedExpressionMaySafepoint(binary.right)
		Local conversion:TCompilerIrConversion = TCompilerIrConversion(expression)
		If conversion And EmbeddedSafepointFreeScalarType(conversion.semanticType) And EmbeddedSafepointFreeScalarType(conversion.operand.semanticType) Then Return EmbeddedExpressionMaySafepoint(conversion.operand)
		Local fieldAccess:TCompilerIrFieldAccess = TCompilerIrFieldAccess(expression)
		If fieldAccess Then Return EmbeddedExpressionMaySafepoint(fieldAccess.receiver)
		Local arrayLength:TCompilerIrArrayLength = TCompilerIrArrayLength(expression)
		If arrayLength Then Return EmbeddedExpressionMaySafepoint(arrayLength.receiver)
		Local stringLength:TCompilerIrStringLength = TCompilerIrStringLength(expression)
		If stringLength Then Return EmbeddedExpressionMaySafepoint(stringLength.receiver)
		Local arrayElement:TCompilerIrArrayElement = TCompilerIrArrayElement(expression)
		If arrayElement Then
			If EmbeddedExpressionMaySafepoint(arrayElement.receiver) Then Return True
			For Local index:TCompilerIrExpression = EachIn arrayElement.indexes
				If EmbeddedExpressionMaySafepoint(index) Then Return True
			Next
			Return False
		End If
		Local pointerElement:TCompilerIrPointerElement = TCompilerIrPointerElement(expression)
		If pointerElement Then Return EmbeddedExpressionMaySafepoint(pointerElement.receiver) Or EmbeddedExpressionMaySafepoint(pointerElement.index)
		Local materialize:TCompilerIrMaterialize = TCompilerIrMaterialize(expression)
		If materialize Then Return EmbeddedExpressionMaySafepoint(materialize.value) Or EmbeddedExpressionMaySafepoint(materialize.expression)
		' Calls, allocations, allocating conversions and any future expression
		' kind remain safepoints until their IR contract explicitly proves otherwise.
		Return True
	End Method

	Method EmbeddedSafepointFreeScalarType:Int(typeName:String)
		Local normalized:String = typeName.Trim().ToLower()
		Select normalized
			Case "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t", "float", "double"
				Return True
		End Select
		Return enumTypes.Contains(normalized)
	End Method

	Method EmbeddedBlockMaySafepoint:Int(block:TCompilerIrBlock)
		If Not block Then Return False
		For Local statement:TCompilerIrStatement = EachIn block.statements
			If EmbeddedStatementMaySafepoint(statement) Then Return True
		Next
		Return False
	End Method

	Method EmbeddedStatementMaySafepoint:Int(statement:TCompilerIrStatement)
		If Not statement Then Return False
		Local variable:TCompilerIrVariableDeclaration = TCompilerIrVariableDeclaration(statement)
		If variable Then Return EmbeddedExpressionMaySafepoint(variable.initializer)
		Local assignment:TCompilerIrAssignment = TCompilerIrAssignment(statement)
		If assignment Then Return EmbeddedExpressionMaySafepoint(assignment.target) Or EmbeddedExpressionMaySafepoint(assignment.value)
		Local expressionStatement:TCompilerIrExpressionStatement = TCompilerIrExpressionStatement(statement)
		If expressionStatement Then Return EmbeddedExpressionMaySafepoint(expressionStatement.expression)
		Local returnStatement:TCompilerIrReturn = TCompilerIrReturn(statement)
		If returnStatement Then Return returnStatement.cleanupSteps.length > 0 Or EmbeddedExpressionMaySafepoint(returnStatement.expression)
		Local assertStatement:TCompilerIrAssert = TCompilerIrAssert(statement)
		If assertStatement Then Return EmbeddedExpressionMaySafepoint(assertStatement.condition) Or EmbeddedExpressionMaySafepoint(assertStatement.message)
		Local ifStatement:TCompilerIrIf = TCompilerIrIf(statement)
		If ifStatement Then
			If EmbeddedExpressionMaySafepoint(ifStatement.condition) Or EmbeddedBlockMaySafepoint(ifStatement.thenBody) Or EmbeddedBlockMaySafepoint(ifStatement.elseBody) Then Return True
			For Local clause:TCompilerIrConditionalClause = EachIn ifStatement.elseIfClauses
				If EmbeddedExpressionMaySafepoint(clause.condition) Or EmbeddedBlockMaySafepoint(clause.body) Then Return True
			Next
			Return False
		End If
		Local whileStatement:TCompilerIrWhile = TCompilerIrWhile(statement)
		If whileStatement Then Return EmbeddedExpressionMaySafepoint(whileStatement.condition) Or EmbeddedBlockMaySafepoint(whileStatement.body)
		Local repeatStatement:TCompilerIrRepeat = TCompilerIrRepeat(statement)
		If repeatStatement Then Return EmbeddedExpressionMaySafepoint(repeatStatement.condition) Or EmbeddedBlockMaySafepoint(repeatStatement.body)
		Local rangeStatement:TCompilerIrForRange = TCompilerIrForRange(statement)
		If rangeStatement Then
			Return EmbeddedExpressionMaySafepoint(rangeStatement.target) Or EmbeddedExpressionMaySafepoint(rangeStatement.initialValue) Or EmbeddedExpressionMaySafepoint(rangeStatement.limit) Or EmbeddedExpressionMaySafepoint(rangeStatement.stepExpression) Or EmbeddedBlockMaySafepoint(rangeStatement.body)
		End If
		Local loopControl:TCompilerIrLoopControl = TCompilerIrLoopControl(statement)
		If loopControl Then Return loopControl.cleanupSteps.length > 0
		' Exceptions, Using, Yield, Release, object iteration, Data operations and
		' unfamiliar future statements retain their root frame conservatively.
		Return True
	End Method

	Method RegisterEmbeddedRootLocal:Int(variable:TCompilerIrVariableDeclaration)
		If Not currentEmbeddedRootFrame Or Not variable Or variable.storage <> "local" Or variable.callableReturnType.length Then Return False
		If variable.isStaticArray Then
			If Not EmbeddedGcRootStorageType(variable.staticArrayElementType) Then Return False
		Else If Not EmbeddedGcRootStorageType(variable.semanticType) Then
			Return False
		End If
		If Not picoRootLocals.Contains(variable.symbolId) Then
			picoRootLocals.Insert(variable.symbolId, variable)
			picoRootLocalOrder :+ [variable]
		End If
		Return True
	End Method

	Method RegisterEmbeddedExceptionRoot:String(symbolId:String, name:String, semanticType:String, source:TCompilerSourceLocation)
		Local variable:TCompilerIrVariableDeclaration = New TCompilerIrVariableDeclaration
		variable.symbolId = symbolId
		variable.name = name
		variable.semanticType = semanticType
		variable.storage = "local"
		variable.source = source
		Local localName:String = LocalName(symbolId, name)
		localNames.Insert(symbolId, localName)
		RegisterEmbeddedRootLocal(variable)
		Return localName
	End Method

	Method RegisterEmbeddedScopeTemporary:String(temporaryId:String, semanticType:String, source:TCompilerSourceLocation, volatileRoot:Int = False)
		If Not EmbeddedObjectTypes() Or Not currentModule Or Not currentModule.embeddedMulticore Or Not EmbeddedGcRootStorageType(semanticType) Then Return ""
		Local variable:TCompilerIrVariableDeclaration = New TCompilerIrVariableDeclaration
		variable.symbolId = "pico.scope." + temporaryId
		variable.name = "value"
		variable.semanticType = semanticType
		variable.storage = "local"
		variable.source = source
		variable.isVolatile = volatileRoot
		If Not RegisterEmbeddedRootLocal(variable) Then Return ""
		Return LocalName(variable.symbolId, variable.name)
	End Method

	Method RegisterEmbeddedLoopVariable:Int(symbolId:String, name:String, semanticType:String, source:TCompilerSourceLocation, volatileRoot:Int = False)
		Local variable:TCompilerIrVariableDeclaration = New TCompilerIrVariableDeclaration
		variable.symbolId = symbolId
		variable.name = name
		variable.semanticType = semanticType
		variable.storage = "local"
		variable.source = source
		variable.isVolatile = volatileRoot
		Return RegisterEmbeddedRootLocal(variable)
	End Method

	Method EmbeddedRootedSymbolStorage:Int(expression:TCompilerIrExpression)
		Local reference:TCompilerIrSymbolReference = TCompilerIrSymbolReference(expression)
		If Not reference Or reference.isByReference Then Return False
		If picoRootLocals.Contains(reference.symbolId) Then Return True
		If Not currentEmbeddedRootFrame Or Not currentRoutine Then Return False
		If currentRoutine.receiver And reference.symbolId = currentRoutine.receiver.symbolId Then Return EmbeddedGcRootStorageType(currentRoutine.receiver.semanticType)
		For Local parameter:TCompilerIrParameter = EachIn currentRoutine.parameters
			If reference.symbolId = parameter.symbolId Then Return parameter.passingMode <> PARAMETER_PASS_VAR And Not parameter.isStaticArray And EmbeddedGcRootStorageType(parameter.semanticType)
		Next
		Return False
	End Method

	Method EmbeddedRootedExistingTarget:Int(expression:TCompilerIrExpression)
		If EmbeddedRootedSymbolStorage(expression) Then Return True
		Local indexed:TCompilerIrArrayElement = TCompilerIrArrayElement(expression)
		If indexed Then
			If indexed.rank <> 1 Or indexed.indexes.length <> 1 Or indexed.structId.length Or indexed.importedStructId.length Then Return False
			' A literal or scalar symbol has no hidden managed receiver to keep live.
			If Not TCompilerIrLiteral(indexed.indexes[0]) And Not TCompilerIrSymbolReference(indexed.indexes[0]) Then Return False
			If EmbeddedExpressionMaySafepoint(indexed.indexes[0]) Then Return False
			If indexed.isStaticArray Then
				If EmbeddedStableStaticArrayStorage(indexed.receiver) Then Return True
				If TCompilerIrFieldAccess(indexed.receiver) Then Return EmbeddedRootedExistingTarget(indexed.receiver)
				Return False
			End If
			If Not EmbeddedArrayStorageType(indexed.receiver.semanticType) Then Return False
			Return EmbeddedRootedSymbolStorage(indexed.receiver)
		End If
		Local fieldAccess:TCompilerIrFieldAccess = TCompilerIrFieldAccess(expression)
		If Not fieldAccess Or fieldAccess.receiverIsPointer Or fieldAccess.structId.length Or fieldAccess.importedStructId.length Then Return False
		If Not EmbeddedObjectStorageType(fieldAccess.receiver.semanticType) Then Return False
		' The field owner must itself remain in a published root slot across polls.
		Return EmbeddedRootedSymbolStorage(fieldAccess.receiver)
	End Method

	Method EmbeddedStableStaticArrayStorage:Int(expression:TCompilerIrExpression)
		Local reference:TCompilerIrSymbolReference = TCompilerIrSymbolReference(expression)
		If Not reference Then Return False
		Return stableStaticArraySymbols.Contains(reference.symbolId)
	End Method

	Method ExceptionLeaveStatement:String(indent:String)
		If EmbeddedObjectTypes() Then Return indent + "bmx_embedded_exception_leave();~n"
		Return indent + "bbExLeave();~n"
	End Method

	Method EmitEmbeddedRootLocalDeclarations:String(indent:String)
		Local result:String
		For Local variable:TCompilerIrVariableDeclaration = EachIn picoRootLocalOrder
			Local name:String = LocalName(variable.symbolId, variable.name)
			If variable.isStaticArray Then
				result :+ indent + CType(variable.staticArrayElementType, variable.source) + " " + name + "[" + variable.staticArrayLength + "] = {0};~n"
			Else
				result :+ indent + CVariableDeclaration(variable, name) + " = " + CDefaultValue(variable.semanticType) + ";~n"
			End If
		Next
		Return result
	End Method

	Method AppendEmbeddedStaticArrayRootSlots(variable:TCompilerIrVariableDeclaration, name:String, slots:String[] Var)
		If Not variable Or Not variable.isStaticArray Or Not EmbeddedGcRootStorageType(variable.staticArrayElementType) Then Return
		For Local index:Int = 0 Until variable.staticArrayLength
			slots :+ [EmbeddedRootSlotExpression(variable.staticArrayElementType, "&" + name + "[" + index + "]")]
		Next
	End Method

	Method EmbeddedRootSlotExpressions:String[](includeGlobals:Int = True)
		Local slots:String[] = New String[0]
		If currentRoutine And currentRoutine.receiver And EmbeddedGcRootStorageType(currentRoutine.receiver.semanticType) Then
			Local receiverAddress:String = "&" + LocalName(currentRoutine.receiver.symbolId, currentRoutine.receiver.name)
			If EmbeddedManagedStructType(currentRoutine.receiver.semanticType) Then receiverAddress = LocalName(currentRoutine.receiver.symbolId, currentRoutine.receiver.name)
			slots :+ [EmbeddedRootSlotExpression(currentRoutine.receiver.semanticType, receiverAddress)]
		End If
		If currentRoutine Then
			For Local parameter:TCompilerIrParameter = EachIn currentRoutine.parameters
				If parameter.isStaticArray Then
					If EmbeddedManagedStructType(parameter.staticArrayElementType) Then
						For Local index:Int = 0 Until parameter.staticArrayLength
							slots :+ [EmbeddedRootSlotExpression(parameter.staticArrayElementType, "&" + LocalName(parameter.symbolId, parameter.name) + "[" + index + "]")]
						Next
					End If
					Continue
				End If
				If parameter.callableReturnType.length Or Not EmbeddedGcRootStorageType(parameter.semanticType) Then Continue
				Local address:String = "&" + LocalName(parameter.symbolId, parameter.name)
				If parameter.passingMode = PARAMETER_PASS_VAR Then address = LocalName(parameter.symbolId, parameter.name)
				slots :+ [EmbeddedRootSlotExpression(parameter.semanticType, address)]
			Next
		End If
		For Local variable:TCompilerIrVariableDeclaration = EachIn picoRootLocalOrder
			If variable.isStaticArray Then
				AppendEmbeddedStaticArrayRootSlots(variable, LocalName(variable.symbolId, variable.name), slots)
			Else
				slots :+ [EmbeddedRootSlotExpression(variable.semanticType, "&" + LocalName(variable.symbolId, variable.name))]
			End If
		Next
		For Local temporaryId:String = EachIn temporaryOrder
			Local temporaryType:String = String(temporaryTypes.ValueForKey(temporaryId))
			If temporaryAddressValues.Contains(temporaryId) Or String(temporaryCallableReturns.ValueForKey(temporaryId)).length Or Not EmbeddedGcRootStorageType(temporaryType) Then Continue
			slots :+ [EmbeddedRootSlotExpression(temporaryType, "&" + TemporaryName(temporaryId))]
		Next
		If currentIsMain And includeGlobals Then
			For Local variable:TCompilerIrVariableDeclaration = EachIn allVariables
				If Not variable Or variable.storage <> "global" Or variable.callableReturnType.length Then Continue
				If variable.isStaticArray Then
					AppendEmbeddedStaticArrayRootSlots(variable, SymbolName(variable.symbolId, variable.name), slots)
				Else If EmbeddedGcRootStorageType(variable.semanticType) Then
					slots :+ [EmbeddedRootSlotExpression(variable.semanticType, "&" + SymbolName(variable.symbolId, variable.name))]
				End If
			Next
		End If
		Return slots
	End Method

	Method EmbeddedGlobalRootSlotExpressions:String[]()
		Local slots:String[] = New String[0]
		For Local variable:TCompilerIrVariableDeclaration = EachIn allVariables
			If Not variable Or variable.storage <> "global" Or variable.callableReturnType.length Then Continue
			If variable.isStaticArray Then
				AppendEmbeddedStaticArrayRootSlots(variable, SymbolName(variable.symbolId, variable.name), slots)
			Else If EmbeddedGcRootStorageType(variable.semanticType) Then
				slots :+ [EmbeddedRootSlotExpression(variable.semanticType, "&" + SymbolName(variable.symbolId, variable.name))]
			End If
		Next
		Return slots
	End Method

	Method EmitEmbeddedRootFrameSetup:String(indent:String, includeGlobals:Int = True)
		If Not currentEmbeddedRootFrame Then Return ""
		Local slots:String[] = EmbeddedRootSlotExpressions(includeGlobals)
		Local result:String = indent + "BMXEmbeddedRootFrame bmx_embedded_root_frame;~n"
		If slots.length Then
			result :+ indent + "BMXEmbeddedRootSlot bmx_embedded_root_slots[" + slots.length + "] = { "
			For Local index:Int = 0 Until slots.length
				If index Then result :+ ", "
				result :+ slots[index]
			Next
			result :+ " };~n"
			result :+ indent + "bmx_embedded_root_frame_enter(&bmx_embedded_root_frame, bmx_embedded_root_slots, " + slots.length + ");~n"
		Else
			result :+ indent + "bmx_embedded_root_frame_enter(&bmx_embedded_root_frame, 0, 0);~n"
		End If
		Return result
	End Method

	Method EmitEmbeddedPersistentGlobalRootSetup:String(indent:String)
		Local slots:String[] = EmbeddedGlobalRootSlotExpressions()
		If Not slots.length Then Return ""
		Local result:String = indent + "static BMXEmbeddedRootFrame bmx_embedded_global_root_frame;~n"
		result :+ indent + "static BMXEmbeddedRootSlot bmx_embedded_global_root_slots[" + slots.length + "] = { "
		For Local index:Int = 0 Until slots.length
			If index Then result :+ ", "
			result :+ slots[index]
		Next
		result :+ " };~n"
		Return result + indent + "bmx_embedded_root_frame_enter(&bmx_embedded_global_root_frame, bmx_embedded_global_root_slots, " + slots.length + ");~n"
	End Method

	Method EmitEmbeddedRootFrameLeave:String(indent:String)
		If currentEmbeddedRootFrame Then Return indent + "bmx_embedded_root_frame_leave(&bmx_embedded_root_frame);~n"
		Return ""
	End Method

	Method EmitEmbeddedGCPoll:String(indent:String)
		If EmbeddedObjectTypes() And currentModule And currentModule.embeddedMulticore And Not embeddedUnrootedScopeDepth Then Return indent + "bmx_embedded_gc_poll();~n"
		Return ""
	End Method

	Method EmitCoverageFunctionEntry:String(routine:TCompilerIrFunction, indent:String)
		If Not runtimeTypes Or Not currentCoverageInstrumentation Or Not routine Or Not routine.coverageFunction Or Not routine.source Or Not routine.source.path.length Or routine.source.line <= 0 Then Return ""
		Return indent + "bbCoverageUpdateFunctionLineInfo(" + CQuoted(routine.source.path.Replace("\", "/")) + ", " + CQuoted(routine.coverageName) + ", " + routine.source.line + ");~n"
	End Method

	Method EmitCoveragePoint:String(statement:TCompilerIrStatement, indent:String)
		If Not runtimeTypes Or Not currentCoverageInstrumentation Or Not statement Or Not statement.coveragePoint Or Not statement.source Or Not statement.source.path.length Or statement.source.line <= 0 Then Return ""
		Return indent + "bbCoverageUpdateLineInfo(" + CQuoted(statement.source.path.Replace("\", "/")) + ", " + statement.source.line + ");~n"
	End Method

	Function EmbeddedBaseInitializerAbiName:String(abiName:String)
		Return "_" + abiName + "_EmbeddedBaseInit"
	End Function

	Method CountGdbLocalName(sourceName:String)
		If Not sourceName.length Then Return
		Local key:String = sourceName.ToLower()
		Local count:Int = Int(String(gdbLocalNameCounts.ValueForKey(key)))
		gdbLocalNameCounts.Insert(key, String(count + 1))
	End Method

	Method CollectGdbLocalNames(block:TCompilerIrBlock)
		If Not block Then Return
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local variable:TCompilerIrVariableDeclaration = TCompilerIrVariableDeclaration(statement)
			If variable Then CountGdbLocalName(variable.name); Continue
			Local conditional:TCompilerIrIf = TCompilerIrIf(statement)
			If conditional Then
				CollectGdbLocalNames(conditional.thenBody)
				For Local clause:TCompilerIrConditionalClause = EachIn conditional.elseIfClauses
					CollectGdbLocalNames(clause.body)
				Next
				CollectGdbLocalNames(conditional.elseBody)
				Continue
			End If
			Local selected:TCompilerIrSelect = TCompilerIrSelect(statement)
			If selected Then
				For Local selectedCase:TCompilerIrSelectCase = EachIn selected.cases
					CollectGdbLocalNames(selectedCase.body)
				Next
				CollectGdbLocalNames(selected.defaultBody)
				Continue
			End If
			Local attempted:TCompilerIrTry = TCompilerIrTry(statement)
			If attempted Then
				CollectGdbLocalNames(attempted.body)
				For Local caught:TCompilerIrCatch = EachIn attempted.catches
					CountGdbLocalName(caught.parameterName)
					CollectGdbLocalNames(caught.body)
				Next
				CollectGdbLocalNames(attempted.finallyBody)
				Continue
			End If
			Local usingStatement:TCompilerIrUsing = TCompilerIrUsing(statement)
			If usingStatement Then
				For Local resource:TCompilerIrUsingResource = EachIn usingStatement.resources
					If resource.variable Then CountGdbLocalName(resource.variable.name)
				Next
				CollectGdbLocalNames(usingStatement.body)
				Continue
			End If
			Local whileStatement:TCompilerIrWhile = TCompilerIrWhile(statement)
			If whileStatement Then CollectGdbLocalNames(whileStatement.body); Continue
			Local repeatStatement:TCompilerIrRepeat = TCompilerIrRepeat(statement)
			If repeatStatement Then CollectGdbLocalNames(repeatStatement.body); Continue
			Local rangeLoop:TCompilerIrForRange = TCompilerIrForRange(statement)
			If rangeLoop Then CountGdbLocalName(rangeLoop.variableName); CollectGdbLocalNames(rangeLoop.body); Continue
			Local arrayLoop:TCompilerIrForEachArray = TCompilerIrForEachArray(statement)
			If arrayLoop Then CountGdbLocalName(arrayLoop.variableName); CollectGdbLocalNames(arrayLoop.body); Continue
			Local stringLoop:TCompilerIrForEachString = TCompilerIrForEachString(statement)
			If stringLoop Then CountGdbLocalName(stringLoop.variableName); CollectGdbLocalNames(stringLoop.body); Continue
			Local staticArrayLoop:TCompilerIrForEachStaticArray = TCompilerIrForEachStaticArray(statement)
			If staticArrayLoop Then CountGdbLocalName(staticArrayLoop.variableName); CollectGdbLocalNames(staticArrayLoop.body); Continue
			Local objectLoop:TCompilerIrForEachObject = TCompilerIrForEachObject(statement)
			If objectLoop Then CountGdbLocalName(objectLoop.variableName); CollectGdbLocalNames(objectLoop.body)
		Next
	End Method

	Method PrepareGdbLocalNames(routine:TCompilerIrFunction)
		gdbLocalNameCounts = New TMap
		If Not currentModule Or Not currentModule.gdbDebug Or Not routine Then Return
		If routine.receiver Then CountGdbLocalName(routine.receiver.name)
		For Local parameter:TCompilerIrParameter = EachIn routine.parameters
			CountGdbLocalName(parameter.name)
		Next
		CollectGdbLocalNames(routine.body)
	End Method

	Method StructDefaultHelperName:String(typeName:String)
		Local normalized:String = typeName.ToLower()
		Local irStruct:TCompilerIrStruct = TCompilerIrStruct(structTypes.ValueForKey(normalized))
		If irStruct Then
			If Not irStruct.constructorFunctionIds.length Then Return StructNewHelperName(irStruct.structId, "")
			For Local functionId:String = EachIn irStruct.constructorFunctionIds
				Local constructor:TCompilerIrFunction = FunctionById(functionId)
				If constructor And Not constructor.parameters.length Then Return StructNewHelperName(irStruct.structId, functionId)
			Next
			Return StructNewHelperName(irStruct.structId, "")
		End If
		Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructTypes.ValueForKey(normalized))
		If importedStruct Then Return ImportedStructDefaultHelperName(importedStruct)
		Return ""
	End Method

	Method StaticStructArrayDefaultHelperName:String(variable:TCompilerIrVariableDeclaration)
		If variable.staticArrayStructId.length Then
			Local irStruct:TCompilerIrStruct = StructById(variable.staticArrayStructId)
			If Not irStruct Then Return ""
			Local helperName:String = StructNewHelperName(irStruct.structId, "")
			For Local functionId:String = EachIn irStruct.constructorFunctionIds
				Local constructor:TCompilerIrFunction = FunctionById(functionId)
				If constructor And Not constructor.parameters.length Then
					helperName = StructNewHelperName(irStruct.structId, functionId)
					Exit
				End If
			Next
			Return helperName
		End If
		If variable.staticArrayImportedStructId.length Then
			Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(variable.staticArrayImportedStructId))
			Return ImportedStructDefaultHelperName(importedStruct)
		End If
		Return ""
	End Method

	Method ImportedStructDefaultHelperName:String(importedStruct:TCompilerIrImportedStruct)
		If Not importedStruct Then Return ""
		For Local routine:TCompilerIrImportedStructRoutine = EachIn importedStruct.routines
			If routine.isConstructor And Not routine.parameters.length And routine.objectNewAbiName.length Then Return routine.objectNewAbiName
		Next
		If importedStruct.abiName.length Then Return importedStruct.abiName + "_New_ObjectNew"
		Return ""
	End Method

	Method EmitStaticArrayInitialization:String(variable:TCompilerIrVariableDeclaration, name:String, indent:String)
		Local elementInitializer:String = CDefaultValue(variable.staticArrayElementType)
		If variable.staticArrayStructId.length Or variable.staticArrayImportedStructId.length Then
			Local helperName:String = StaticStructArrayDefaultHelperName(variable)
			If Not helperName.length Then
				AddDiagnostic("BMXC2072", TBccMessages.CBackendStaticArrayStructElementDefaultHelperMissing(variable.staticArrayElementType), variable.source)
				Return ""
			End If
			elementInitializer = helperName + "()"
		Else If elementInitializer = "0" Then
			Return ""
		End If
		Local indexName:String = "bmx_static_init_" + SafeIdentifier(variable.symbolId)
		Local result:String = indent + "for (" + StaticArrayIndexCType() + " " + indexName + " = 0; " + indexName + " < (" + StaticArrayIndexCType() + ")" + variable.staticArrayLength + "; " + indexName + " = " + indexName + " + 1) {~n"
		result :+ indent + "    " + name + "[" + indexName + "] = " + elementInitializer + ";~n"
		Return result + indent + "}~n"
	End Method

	Method ArrayCallableDebugTypeTag:String(returnType:String, parameters:TCompilerIrParameter[], rank:Int, callingConvention:String = "c")
		If rank < 1 Then Return "?"
		Local result:String = "["
		For Local dimension:Int = 1 Until rank
			result :+ ","
		Next
		Local callableTag:String = CallableDebugTypeTag(returnType, parameters, callingConvention)
		If callableTag = "?" Then Return "?"
		Return result + "]" + callableTag
	End Method

	Method CallableDebugTypeTag:String(returnType:String, parameters:TCompilerIrParameter[], callingConvention:String = "c")
		Local result:String = "("
		For Local index:Int = 0 Until parameters.length
			If index Then result :+ ","
			Local parameterTag:String = ParameterDebugTypeTag(parameters[index])
			If parameterTag = "?" Then Return "?"
			result :+ parameterTag
		Next
		result :+ ")"
		If returnType.Trim().ToLower() <> "void" Then
			Local returnTag:String = DebugTypeTag(returnType)
			If returnTag = "?" Then Return "?"
			result :+ returnTag
		End If
		If callingConvention.ToLower() = "stdcall" Then result :+ "!W"
		Return result
	End Method

	Method ParameterDebugTypeTag:String(parameter:TCompilerIrParameter)
		If Not parameter Then Return "?"
		Local result:String
		If parameter.callableReturnType.length Then result = CallableDebugTypeTag(parameter.callableReturnType, parameter.callableParameters, parameter.callableCallingConvention) Else result = DebugTypeTag(parameter.semanticType)
		If result <> "?" And parameter.passingMode = PARAMETER_PASS_VAR Then result = "&" + result
		Return result
	End Method

	Method RuntimeStringPointer:String(literalId:String)
		Local result:String = String(stringNames.ValueForKey(literalId))
		If result.length Then Return result
		Return "&bbEmptyString"
	End Method

	Method LpShared:Int(variable:TCompilerIrVariableDeclaration)
		If Not variable Then Return False
		For Local entry:TCompilerIrMetadataEntry = EachIn variable.metadata
			If entry.key.ToLower() = "lp_shared" Then Return True
		Next
		Return False
	End Method

	Method EmitPrototype:String(routine:TCompilerIrFunction)
		Local parameters:String
		If routine.receiver Then parameters :+ CParameterDeclaration(routine.receiver, LocalName(routine.receiver.symbolId, routine.receiver.name), routine.source)
		For Local index:Int = 0 Until routine.parameters.length
			If index Or routine.receiver Then parameters :+ ", "
			Local parameter:TCompilerIrParameter = routine.parameters[index]
			parameters :+ CParameterDeclaration(parameter, LocalName(parameter.symbolId, parameter.name), routine.source)
		Next
		If Not parameters.length Then parameters = "void"
		Local linkage:String
		If routine.hasInternalLinkage Then linkage = "static "
		Return linkage + CFunctionDeclaration(routine.returnType, routine.callableReturnType, routine.callableReturnParameters, FunctionName(routine.functionId), parameters, routine.source, routine.callingConvention, routine.callableReturnCallingConvention)
	End Method

	Method EmitFunction:String(routine:TCompilerIrFunction)
		localNames = New TMap
		ResetTemporaries()
		picoRootLocals = New TMap
		picoRootLocalOrder = New TCompilerIrVariableDeclaration[0]
		stableStaticArraySymbols = New TMap
		For Local variable:TCompilerIrVariableDeclaration = EachIn allVariables
			If variable And variable.storage = "global" And variable.isStaticArray Then stableStaticArraySymbols.Insert(variable.symbolId, variable)
		Next
		embeddedUnrootedScopeDepth = 0
		currentEmbeddedRootFrame = EmbeddedObjectTypes() And ((currentModule And currentModule.embeddedMulticore) Or routine.debugInstrumentation Or (currentModule And currentModule.gdbDebug) Or routine.isIteratorFactory Or routine.isIteratorMoveNext Or routine.isIteratorCurrent Or routine.isIteratorClose Or EmbeddedBlockMaySafepoint(routine.body))
		currentIsMain = routine.isGlobalEntry
		Local picoModuleInitializer:Int = currentIsMain And (EmbeddedModuleUnit() Or (currentModule.targetPlatform = "esp32ulp" And currentModule.initializationPlan And currentModule.initializationPlan.unitKind = IR_UNIT_MODULE))
		currentDebugInstrumentation = routine.debugInstrumentation
		currentCoverageInstrumentation = routine.coverageInstrumentation
		currentDebugScope = routine.debugScope
		currentReturnType = routine.returnType
		currentCallableReturnType = routine.callableReturnType
		currentCallableReturnParameters = routine.callableReturnParameters
		currentCallableReturnCallingConvention = routine.callableReturnCallingConvention
		currentRoutine = routine
		PrepareGdbLocalNames(routine)
		currentIteratorFactory = Null
		currentIteratorStateClass = Null
		currentIteratorReceiverName = ""
		nextCleanupReturnId = 0
		nextTryFinallyId = 0
		debugStatementIndex = 0
		ResetDebugControlFlow()
		If Not currentIsMain Then
			If routine.receiver Then localNames.Insert(routine.receiver.symbolId, LocalName(routine.receiver.symbolId, routine.receiver.name))
			For Local parameter:TCompilerIrParameter = EachIn routine.parameters
				localNames.Insert(parameter.symbolId, LocalName(parameter.symbolId, parameter.name))
			Next
		End If
		If routine.isIteratorMoveNext Or routine.isIteratorClose Then ConfigureIteratorStorage(routine)
		Local debugDeclarations:String = EmitDebugLocalDeclarations(routine.body, "    ")
		If DebugEnabled() Then debugScopeDepth = 1
		Local body:String
		Local iteratorSpecial:Int = routine.isIteratorFactory Or routine.isIteratorMoveNext Or routine.isIteratorCurrent Or routine.isIteratorClose
		If routine.isAbstract Then
			body :+ "    brl_blitz_NullMethodError();~n"
			If routine.returnType.ToLower() <> "void" Then body :+ "    return " + CurrentReturnDefault(routine.source) + ";~n"
		Else If routine.isIteratorFactory Then
			body :+ EmitIteratorFactoryBody(routine, "    ")
		Else If routine.isIteratorMoveNext Then
			body :+ EmitIteratorMoveNextBody(routine, "    ")
		Else If routine.isIteratorCurrent Then
			body :+ EmitIteratorCurrentBody(routine, "    ")
		Else If routine.isIteratorClose Then
			body :+ EmitIteratorCloseBody(routine, "    ")
		Else If routine.lifecycleKind = IR_LIFECYCLE_CONSTRUCTOR Then
			If routine.ownerStructId.length Then
				body :+ EmitStructConstructorPrologue(routine, LocalName(routine.receiver.symbolId, routine.receiver.name), "    ")
			Else
				Local owner:TCompilerIrClass = ClassById(routine.ownerClassId)
				body :+ EmitConstructorPrologue(owner, LocalName(routine.receiver.symbolId, routine.receiver.name), routine, "    ")
			End If
		End If
		If Not routine.isAbstract And Not iteratorSpecial Then body :+ EmitBlockContents(routine.body, "    ", False)
		body :+ EmitGdbGeneratedLineReset("    ")
		If routine.lifecycleKind = IR_LIFECYCLE_DESTRUCTOR Then
			Local owner:TCompilerIrClass = ClassById(routine.ownerClassId)
			Local receiverName:String = LocalName(routine.receiver.symbolId, routine.receiver.name)
			If EmbeddedObjectTypes() Then
				' The Embedded heap owns physical reclamation. Inheritance is rejected
				' for this profile, so there is no runtime base destructor to call.
			Else If owner And owner.baseClassId.length Then
				Local baseClass:TCompilerIrClass = ClassById(owner.baseClassId)
				body :+ "    " + EffectiveDestructorName(baseClass) + "((" + EffectiveDestructorReceiverType(baseClass) + ")" + receiverName + ");~n"
			Else If owner And owner.baseImportedClassId.length Then
				Local importedBase:TCompilerIrImportedClass = ImportedClassById(owner.baseImportedClassId)
				If importedBase And importedBase.destructorFunctionId.length Then
					body :+ "    " + FunctionName(importedBase.destructorFunctionId) + "((" + ImportedDestructorReceiverType(importedBase) + ")" + receiverName + ");~n"
				Else
					body :+ "    bbObjectDtor((BBOBJECT)" + receiverName + ");~n"
				End If
			Else
				body :+ "    bbObjectDtor((BBOBJECT)" + receiverName + ");~n"
			End If
		End If
		If DebugEnabled() Then body :+ "    bbOnDebugLeaveScope();~n"
		body :+ EmitEmbeddedRootFrameLeave("    ")
		If currentIsMain Then body :+ "    return 0;~n"
		If Not currentIsMain And Not routine.isAbstract And Not iteratorSpecial And routine.returnType.ToLower() <> "void" And Not BlockReturnsOnAllPaths(routine.body) Then
			body :+ "    return " + CurrentReturnDefault(routine.source) + ";~n"
		End If
		Local result:String = EmitGdbLineDirective(routine.source, "")
		If picoModuleInitializer Then
			result :+ "int " + currentModule.initializationPlan.initializeFunctionName + "(void)"
		Else If currentIsMain Then
			result :+ "int main(void)"
		Else
			result :+ EmitPrototype(routine)
		End If
		result :+ " {~n"
		If picoModuleInitializer Then
			Local moduleGuard:String = SafeIdentifier(currentModule.initializationPlan.initializeFunctionName + "_inited")
			result :+ "    static int " + moduleGuard + " = 0;~n    if (" + moduleGuard + ") return 0;~n    " + moduleGuard + " = 1;~n"
		End If
		result :+ EmitTemporaryDeclarations("    ")
		result :+ EmitEmbeddedRootLocalDeclarations("    ")
		If picoModuleInitializer Then
			result :+ EmitEmbeddedIncbinRegistration("    ")
			result :+ EmitEmbeddedPersistentGlobalRootSetup("    ")
		Else If currentIsMain And EmbeddedObjectTypes() Then
			result :+ "    bmx_embedded_modules_init();~n"
			result :+ EmitEmbeddedIncbinRegistration("    ")
		End If
		result :+ EmitEmbeddedRootFrameSetup("    ", Not picoModuleInitializer)
		If currentIsMain And currentModule.targetPlatform = "esp32ulp" Then
			For Local dependency:TCompilerIrDependency = EachIn LpModuleDependencies(currentModule)
				result :+ "    " + dependency.initializeFunctionName + "();~n"
			Next
		End If
		result :+ debugDeclarations
		result :+ EmitCoverageFunctionEntry(routine, "    ")
		result :+ EmitDebugScope(currentDebugScope, "    ")
		result :+ body
		Return result + "}~n" + EmitGdbGeneratedLineReset()
	End Method

	Method ConfigureIteratorStorage(routine:TCompilerIrFunction)
		currentIteratorFactory = FunctionById(routine.iteratorFactoryFunctionId)
		currentIteratorStateClass = ClassById(routine.iteratorStateClassId)
		If Not currentIteratorFactory Or Not currentIteratorStateClass Or Not routine.receiver Then Return
		currentIteratorReceiverName = LocalName(routine.receiver.symbolId, routine.receiver.name)
		For Local stateField:TCompilerIrClassField = EachIn currentIteratorStateClass.fields
			localNames.Insert(stateField.fieldId, currentIteratorReceiverName + "->" + FieldName(stateField.declaringClassId, stateField.fieldId))
		Next
		If currentIteratorFactory.receiver And currentIteratorFactory.iteratorSelfFieldId.length Then
			localNames.Insert(currentIteratorFactory.receiver.symbolId, IteratorFieldExpression(currentIteratorFactory.iteratorSelfFieldId))
		End If
	End Method

	Method IteratorFieldExpression:String(fieldId:String)
		If Not currentIteratorStateClass Or Not currentIteratorReceiverName.length Then Return "0"
		Return currentIteratorReceiverName + "->" + FieldName(currentIteratorStateClass.classId, fieldId)
	End Method

	Method EmitIteratorFactoryBody:String(factory:TCompilerIrFunction, indent:String)
		Local stateClass:TCompilerIrClass = ClassById(factory.iteratorStateClassId)
		If Not stateClass Then
			AddDiagnostic("BMXC2095", TBccMessages.CBackendIteratorFactoryStateClassMissing(), factory.source)
			Return indent + "return " + CurrentReturnDefault(factory.source) + ";~n"
		End If
		Local objectType:String = "struct " + ObjectName(stateClass.classId) + " *"
		Local stateName:String = "bmx_iterator_state_" + SafeIdentifier(factory.functionId)
		Local result:String = indent + objectType + stateName + " = (" + objectType + ")bbObjectNew((BBClass *)&" + DescriptorName(stateClass.classId) + ");~n"
		result :+ indent + stateName + "->" + FieldName(stateClass.classId, factory.iteratorStateFieldId) + " = 0;~n"
		If factory.receiver And factory.iteratorSelfFieldId.length Then
			result :+ indent + stateName + "->" + FieldName(stateClass.classId, factory.iteratorSelfFieldId) + " = " + LocalName(factory.receiver.symbolId, factory.receiver.name) + ";~n"
		End If
		For Local parameter:TCompilerIrParameter = EachIn factory.parameters
			result :+ indent + stateName + "->" + FieldName(stateClass.classId, parameter.symbolId) + " = " + LocalName(parameter.symbolId, parameter.name) + ";~n"
		Next
		Return result + indent + "return (" + CType(factory.returnType, factory.source) + ")" + stateName + ";~n"
	End Method

	Method EmitIteratorMoveNextBody:String(routine:TCompilerIrFunction, indent:String)
		If Not currentIteratorFactory Or Not currentIteratorStateClass Then
			AddDiagnostic("BMXC2095", TBccMessages.CBackendIteratorMoveNextFactoryStateMissing(), routine.source)
			Return indent + "return 0;~n"
		End If
		Local stateExpression:String = IteratorFieldExpression(currentIteratorFactory.iteratorStateFieldId)
		Local ownsResources:Int = currentIteratorFactory.iteratorOwnedResources.length > 0
		Local states:Int[]
		CollectIteratorResumeStates(routine.body, states)
		Local bodyIndent:String = indent
		Local result:String
		Local exceptionName:String = "bmx_iterator_" + SafeIdentifier(routine.functionId) + "_exception"
		Local failedName:String = "bmx_iterator_" + SafeIdentifier(routine.functionId) + "_failed"
		If ownsResources Then
			result :+ indent + "BBOBJECT " + exceptionName + " = (BBOBJECT)&bbNullObject;~n"
			result :+ indent + "BBINT " + failedName + " = 0;~n"
			result :+ indent + "bbExTry {~n"
			result :+ indent + "case 0: {~n"
			If DebugEnabled() Then result :+ indent + "    bbOnDebugPushExState();~n"
			bodyIndent :+ "    "
		End If
		result :+ bodyIndent + "switch (" + stateExpression + ") {~n"
		result :+ bodyIndent + "    case 0: " + stateExpression + " = -1; break;~n"
		For Local resumeState:Int = EachIn states
			Local resumeTarget:String = IteratorResumeTarget(routine.body, resumeState)
			result :+ bodyIndent + "    case " + resumeState + ": "
			If resumeTarget = "bmx_iterator_resume_" + resumeState Then result :+ stateExpression + " = -1; "
			result :+ "goto " + resumeTarget + ";~n"
		Next
		result :+ bodyIndent + "    default:"
		If ownsResources Then
			result :+ " bbExLeave();"
			If DebugEnabled() Then result :+ " bbOnDebugPopExState();"
		End If
		result :+ " return 0;~n"
		result :+ bodyIndent + "}~n"
		result :+ EmitBlockContents(routine.body, bodyIndent, False)
		result :+ bodyIndent + stateExpression + " = -1;~n"
		If Not ownsResources Then Return result + bodyIndent + "return 0;~n"
		result :+ bodyIndent + "bbExLeave();~n"
		If DebugEnabled() Then result :+ bodyIndent + "bbOnDebugPopExState();~n"
		result :+ bodyIndent + "return 0;~n"
		result :+ indent + "} break;~n"
		result :+ indent + "case 1: {~n"
		If DebugEnabled() Then result :+ indent + "    bbOnDebugPopExState();~n"
		result :+ indent + "    " + exceptionName + " = bbExCatch();~n"
		result :+ indent + "    " + failedName + " = 1;~n"
		result :+ indent + "} break;~n"
		result :+ indent + "}~n"
		result :+ EmitIteratorOwnedCleanup(currentIteratorFactory, indent)
		result :+ indent + "if (" + failedName + ") bbExThrow((BBObject *)" + exceptionName + ");~n"
		Return result + indent + "return 0;~n"
	End Method

	Method EmitIteratorCurrentBody:String(routine:TCompilerIrFunction, indent:String)
		Local factory:TCompilerIrFunction = FunctionById(routine.iteratorFactoryFunctionId)
		Local stateClass:TCompilerIrClass = ClassById(routine.iteratorStateClassId)
		If Not factory Or Not stateClass Or Not routine.receiver Then Return indent + "return " + CurrentReturnDefault(routine.source) + ";~n"
		Local receiverName:String = LocalName(routine.receiver.symbolId, routine.receiver.name)
		Return indent + "return " + receiverName + "->" + FieldName(stateClass.classId, factory.iteratorCurrentFieldId) + ";~n"
	End Method

	Method EmitIteratorCloseBody:String(routine:TCompilerIrFunction, indent:String)
		Local factory:TCompilerIrFunction = FunctionById(routine.iteratorFactoryFunctionId)
		Local stateClass:TCompilerIrClass = ClassById(routine.iteratorStateClassId)
		If Not factory Or Not stateClass Or Not routine.receiver Then Return indent + "return;~n"
		Local receiverName:String = LocalName(routine.receiver.symbolId, routine.receiver.name)
		Local stateExpression:String = receiverName + "->" + FieldName(stateClass.classId, factory.iteratorStateFieldId)
		Local yields:TCompilerIrYield[]
		' The original yielding body is transferred to MoveNext when the iterator
		' state machine is built; the factory body is then replaced by the state
		' object constructor. Close must inspect the transferred body so it can
		' run the cleanup chain belonging to the current suspension point.
		Local moveNext:TCompilerIrFunction = FunctionById(factory.iteratorMoveNextFunctionId)
		If moveNext Then CollectIteratorYields(moveNext.body, yields)
		Local result:String
		If yields.length Then
			result :+ indent + "switch (" + stateExpression + ") {~n"
			For Local yielded:TCompilerIrYield = EachIn yields
				result :+ indent + "    case " + yielded.resumeState + ":~n"
				result :+ indent + "        " + stateExpression + " = -1;~n"
				result :+ EmitIteratorCloseCleanupSteps(yielded.cleanupSteps, 0, indent + "        ")
				result :+ indent + "        break;~n"
			Next
			result :+ indent + "    default: " + stateExpression + " = -1; break;~n"
			result :+ indent + "}~n"
		Else
			result :+ indent + stateExpression + " = -1;~n"
		End If
		result :+ EmitIteratorOwnedCleanup(factory, indent)
		Return result + indent + "return;~n"
	End Method

	Method CollectIteratorYields(block:TCompilerIrBlock, yields:TCompilerIrYield[] Var)
		If Not block Then Return
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local yielded:TCompilerIrYield = TCompilerIrYield(statement)
			If yielded Then yields :+ [yielded]
			Local conditional:TCompilerIrIf = TCompilerIrIf(statement)
			If conditional Then
				CollectIteratorYields(conditional.thenBody, yields)
				For Local clause:TCompilerIrConditionalClause = EachIn conditional.elseIfClauses
					CollectIteratorYields(clause.body, yields)
				Next
				CollectIteratorYields(conditional.elseBody, yields)
			End If
			Local selected:TCompilerIrSelect = TCompilerIrSelect(statement)
			If selected Then
				For Local selectedCase:TCompilerIrSelectCase = EachIn selected.cases
					CollectIteratorYields(selectedCase.body, yields)
				Next
				CollectIteratorYields(selected.defaultBody, yields)
			End If
			Local nested:TCompilerIrBlock
			If TCompilerIrWhile(statement) Then nested = TCompilerIrWhile(statement).body
			If TCompilerIrRepeat(statement) Then nested = TCompilerIrRepeat(statement).body
			If TCompilerIrForRange(statement) Then nested = TCompilerIrForRange(statement).body
			If TCompilerIrForEachArray(statement) Then nested = TCompilerIrForEachArray(statement).body
			If TCompilerIrForEachString(statement) Then nested = TCompilerIrForEachString(statement).body
			If TCompilerIrForEachStaticArray(statement) Then nested = TCompilerIrForEachStaticArray(statement).body
			If TCompilerIrForEachObject(statement) Then nested = TCompilerIrForEachObject(statement).body
			If TCompilerIrUsing(statement) Then nested = TCompilerIrUsing(statement).body
			If nested Then CollectIteratorYields(nested, yields)
			Local guarded:TCompilerIrTry = TCompilerIrTry(statement)
			If guarded Then
				CollectIteratorYields(guarded.body, yields)
				For Local handler:TCompilerIrCatch = EachIn guarded.catches
					CollectIteratorYields(handler.body, yields)
				Next
				CollectIteratorYields(guarded.finallyBody, yields)
			End If
		Next
	End Method

	Method EmitIteratorCloseCleanupSteps:String(steps:TCompilerIrCleanupStep[], index:Int, indent:String)
		While index < steps.length And (Not steps[index] Or (Not steps[index].usingResources.length And Not steps[index].finallyBody))
			index :+ 1
		Wend
		If index >= steps.length Then Return ""
		Local cleanupStep:TCompilerIrCleanupStep = steps[index]
		Local cleanupId:Int = nextTryFinallyId
		nextTryFinallyId :+ 1
		Local exceptionName:String = "bmx_iterator_close_exception_" + cleanupId
		Local failedName:String = "bmx_iterator_close_failed_" + cleanupId
		' bbExTry declares its jump buffer with a fixed macro-local name. Give
		' every cleanup step a C scope so multiple pending Finally/Using steps
		' can be emitted sequentially without redeclaring that name.
		Local result:String = indent + "{~n"
		Local stepIndent:String = indent + "    "
		result :+ stepIndent + "BBOBJECT " + exceptionName + " = (BBOBJECT)&bbNullObject;~n"
		result :+ stepIndent + "BBINT " + failedName + " = 0;~n"
		result :+ stepIndent + "bbExTry {~n"
		result :+ stepIndent + "case 0: {~n"
		If DebugEnabled() Then result :+ stepIndent + "    bbOnDebugPushExState();~n"
		If cleanupStep.usingResources.length Then result :+ EmitUsingCleanup(cleanupStep.usingResources, stepIndent + "    ", True)
		If cleanupStep.finallyBody Then result :+ EmitBlockContents(cleanupStep.finallyBody, stepIndent + "    ")
		result :+ stepIndent + "    bbExLeave();~n"
		If DebugEnabled() Then result :+ stepIndent + "    bbOnDebugPopExState();~n"
		result :+ stepIndent + "} break;~n"
		result :+ stepIndent + "case 1: {~n"
		If DebugEnabled() Then result :+ stepIndent + "    bbOnDebugPopExState();~n"
		result :+ stepIndent + "    " + exceptionName + " = bbExCatch(); " + failedName + " = 1;~n"
		result :+ stepIndent + "} break;~n"
		result :+ stepIndent + "}~n"
		result :+ EmitIteratorCloseCleanupSteps(steps, index + 1, stepIndent)
		result :+ stepIndent + "if (" + failedName + ") bbExThrow((BBObject *)" + exceptionName + ");~n"
		result :+ indent + "}~n"
		Return result
	End Method

	Method BlockReturnsOnAllPaths:Int(block:TCompilerIrBlock)
		If Not block Then Return False
		For Local statement:TCompilerIrStatement = EachIn block.statements
			If StatementReturnsOnAllPaths(statement) Then Return True
		Next
		Return False
	End Method

	Method StatementReturnsOnAllPaths:Int(statement:TCompilerIrStatement)
		If TCompilerIrReturn(statement) Then Return True
		Local conditional:TCompilerIrIf = TCompilerIrIf(statement)
		If conditional Then
			If Not conditional.elseBody Or Not BlockReturnsOnAllPaths(conditional.thenBody) Or Not BlockReturnsOnAllPaths(conditional.elseBody) Then Return False
			For Local clause:TCompilerIrConditionalClause = EachIn conditional.elseIfClauses
				If Not clause Or Not BlockReturnsOnAllPaths(clause.body) Then Return False
			Next
			Return True
		End If
		Local selected:TCompilerIrSelect = TCompilerIrSelect(statement)
		If selected Then
			If Not selected.defaultBody Then Return False
			For Local selectedCase:TCompilerIrSelectCase = EachIn selected.cases
				If Not selectedCase Or Not BlockReturnsOnAllPaths(selectedCase.body) Then Return False
			Next
			Return BlockReturnsOnAllPaths(selected.defaultBody)
		End If
		Local attempted:TCompilerIrTry = TCompilerIrTry(statement)
		If attempted Then
			If BlockReturnsOnAllPaths(attempted.finallyBody) Then Return True
			If Not BlockReturnsOnAllPaths(attempted.body) Then Return False
			For Local caught:TCompilerIrCatch = EachIn attempted.catches
				If Not caught Or Not BlockReturnsOnAllPaths(caught.body) Then Return False
			Next
			Return True
		End If
		Local usingStatement:TCompilerIrUsing = TCompilerIrUsing(statement)
		If usingStatement Then Return BlockReturnsOnAllPaths(usingStatement.body)
		Return False
	End Method

	Method EmitIteratorOwnedCleanup:String(factory:TCompilerIrFunction, indent:String)
		If Not factory Then Return ""
		Local result:String
		For Local index:Int = factory.iteratorOwnedResources.length - 1 To 0 Step -1
			result :+ EmitUsingCleanup([factory.iteratorOwnedResources[index]], indent, True)
		Next
		Return result
	End Method

	Method CollectIteratorResumeStates(block:TCompilerIrBlock, states:Int[] Var)
		If Not block Then Return
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local yielded:TCompilerIrYield = TCompilerIrYield(statement)
			If yielded Then states :+ [yielded.resumeState]
			Local conditionalIf:TCompilerIrIf = TCompilerIrIf(statement)
			If conditionalIf Then
				CollectIteratorResumeStates(conditionalIf.thenBody, states)
				For Local clause:TCompilerIrConditionalClause = EachIn conditionalIf.elseIfClauses
					CollectIteratorResumeStates(clause.body, states)
				Next
				CollectIteratorResumeStates(conditionalIf.elseBody, states)
			End If
			Local selected:TCompilerIrSelect = TCompilerIrSelect(statement)
			If selected Then
				For Local selectedCase:TCompilerIrSelectCase = EachIn selected.cases
					CollectIteratorResumeStates(selectedCase.body, states)
				Next
				CollectIteratorResumeStates(selected.defaultBody, states)
			End If
			Local whileStatement:TCompilerIrWhile = TCompilerIrWhile(statement)
			If whileStatement Then CollectIteratorResumeStates(whileStatement.body, states)
			Local repeatStatement:TCompilerIrRepeat = TCompilerIrRepeat(statement)
			If repeatStatement Then CollectIteratorResumeStates(repeatStatement.body, states)
			Local rangeStatement:TCompilerIrForRange = TCompilerIrForRange(statement)
			If rangeStatement Then CollectIteratorResumeStates(rangeStatement.body, states)
			Local eachArray:TCompilerIrForEachArray = TCompilerIrForEachArray(statement)
			If eachArray Then CollectIteratorResumeStates(eachArray.body, states)
			Local eachString:TCompilerIrForEachString = TCompilerIrForEachString(statement)
			If eachString Then CollectIteratorResumeStates(eachString.body, states)
			Local eachStatic:TCompilerIrForEachStaticArray = TCompilerIrForEachStaticArray(statement)
			If eachStatic Then CollectIteratorResumeStates(eachStatic.body, states)
			Local eachObject:TCompilerIrForEachObject = TCompilerIrForEachObject(statement)
			If eachObject Then CollectIteratorResumeStates(eachObject.body, states)
			Local usingStatement:TCompilerIrUsing = TCompilerIrUsing(statement)
			If usingStatement Then CollectIteratorResumeStates(usingStatement.body, states)
			Local guarded:TCompilerIrTry = TCompilerIrTry(statement)
			If guarded Then
				CollectIteratorResumeStates(guarded.body, states)
				For Local handler:TCompilerIrCatch = EachIn guarded.catches
					CollectIteratorResumeStates(handler.body, states)
				Next
				CollectIteratorResumeStates(guarded.finallyBody, states)
			End If
		Next
	End Method

	Method IteratorTryEntryLabel:String(guarded:TCompilerIrTry)
		Return "bmx_iterator_" + SafeIdentifier(guarded.tryId) + "_entry"
	End Method

	Method IteratorTryCatchEntryLabel:String(guarded:TCompilerIrTry)
		Return "bmx_iterator_" + SafeIdentifier(guarded.tryId) + "_catch_entry"
	End Method

	Method IteratorBlockHasResumeState:Int(block:TCompilerIrBlock, resumeState:Int)
		If Not block Then Return False
		Local states:Int[]
		CollectIteratorResumeStates(block, states)
		For Local candidate:Int = EachIn states
			If candidate = resumeState Then Return True
		Next
		Return False
	End Method

	Method IteratorResumeTarget:String(block:TCompilerIrBlock, resumeState:Int)
		If Not block Then Return "bmx_iterator_resume_" + resumeState
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local yielded:TCompilerIrYield = TCompilerIrYield(statement)
			If yielded And yielded.resumeState = resumeState Then Return "bmx_iterator_resume_" + resumeState
			Local guarded:TCompilerIrTry = TCompilerIrTry(statement)
			If guarded Then
				If IteratorBlockHasResumeState(guarded.body, resumeState) Then
					If guarded.retainedInIterator Then
						If guarded.finallyBody Then Return IteratorTryEntryLabel(guarded)
						Return IteratorTryCatchEntryLabel(guarded)
					End If
					Return IteratorResumeTarget(guarded.body, resumeState)
				End If
				For Local handler:TCompilerIrCatch = EachIn guarded.catches
					If IteratorBlockHasResumeState(handler.body, resumeState) Then
						If guarded.retainedInIterator And guarded.finallyBody Then Return IteratorTryEntryLabel(guarded)
						Return IteratorResumeTarget(handler.body, resumeState)
					End If
				Next
				If IteratorBlockHasResumeState(guarded.finallyBody, resumeState) Then Return IteratorResumeTarget(guarded.finallyBody, resumeState)
			End If
			Local nestedBlock:TCompilerIrBlock
			If TCompilerIrWhile(statement) Then nestedBlock = TCompilerIrWhile(statement).body
			If TCompilerIrRepeat(statement) Then nestedBlock = TCompilerIrRepeat(statement).body
			If TCompilerIrForRange(statement) Then nestedBlock = TCompilerIrForRange(statement).body
			If TCompilerIrForEachArray(statement) Then nestedBlock = TCompilerIrForEachArray(statement).body
			If TCompilerIrForEachString(statement) Then nestedBlock = TCompilerIrForEachString(statement).body
			If TCompilerIrForEachStaticArray(statement) Then nestedBlock = TCompilerIrForEachStaticArray(statement).body
			If TCompilerIrForEachObject(statement) Then nestedBlock = TCompilerIrForEachObject(statement).body
			If TCompilerIrUsing(statement) Then nestedBlock = TCompilerIrUsing(statement).body
			If nestedBlock And IteratorBlockHasResumeState(nestedBlock, resumeState) Then Return IteratorResumeTarget(nestedBlock, resumeState)
			Local conditional:TCompilerIrIf = TCompilerIrIf(statement)
			If conditional Then
				If IteratorBlockHasResumeState(conditional.thenBody, resumeState) Then Return IteratorResumeTarget(conditional.thenBody, resumeState)
				For Local clause:TCompilerIrConditionalClause = EachIn conditional.elseIfClauses
					If IteratorBlockHasResumeState(clause.body, resumeState) Then Return IteratorResumeTarget(clause.body, resumeState)
				Next
				If IteratorBlockHasResumeState(conditional.elseBody, resumeState) Then Return IteratorResumeTarget(conditional.elseBody, resumeState)
			End If
			Local selected:TCompilerIrSelect = TCompilerIrSelect(statement)
			If selected Then
				For Local selectedCase:TCompilerIrSelectCase = EachIn selected.cases
					If IteratorBlockHasResumeState(selectedCase.body, resumeState) Then Return IteratorResumeTarget(selectedCase.body, resumeState)
				Next
				If IteratorBlockHasResumeState(selected.defaultBody, resumeState) Then Return IteratorResumeTarget(selected.defaultBody, resumeState)
			End If
		Next
		Return "bmx_iterator_resume_" + resumeState
	End Method

	Method DebugEnabled:Int()
		Return runtimeTypes And currentDebugInstrumentation And currentDebugScope
	End Method

	Method ResetDebugControlFlow()
		debugScopeDepth = 0
		predeclaredDebugLocals = New TMap
		loopContinueDebugDepths = New TMap
		loopExitDebugDepths = New TMap
		cleanupResourceDebugDepths = New TMap
		cleanupFinallyDebugDepths = New TMap
	End Method

	Method EmitDebugScope:String(scope:TCompilerIrDebugScope, indent:String)
		If Not DebugEnabled() Or Not scope Then Return ""
		Local count:Int = scope.variables.length
		Local storageCount:Int = count + 1
		Local result:String = indent + "struct { unsigned int kind; const char *name; BBDebugDecl decls[" + storageCount + "]; } bmx_debug_scope = {~n"
		Local scopeKind:String = "BBDEBUGSCOPE_FUNCTION"
		Local scopeName:String = CQuoted(scope.name)
		If scope.scopeKind = IR_DEBUG_SCOPE_LOCAL_BLOCK Then
			scopeKind = "BBDEBUGSCOPE_LOCALBLOCK"
			scopeName = "0"
		End If
		result :+ indent + "    " + scopeKind + ", " + scopeName + ", {~n"
		For Local variable:TCompilerIrDebugVariable = EachIn scope.variables
			Local typeTag:String = DebugVariableTypeTag(variable)
			If typeTag = "?" Then
				AddDiagnostic("BMXC2084", TBccMessages.CBackendDebugVariableTypetagIncomplete(variable.name, variable.semanticType), Null)
				Continue
			End If
			If variable.declarationKind = IR_DEBUG_DECL_CONSTANT Then
				result :+ indent + "        { BBDEBUGDECL_CONST, " + CQuoted(variable.name) + ", " + CQuoted(typeTag) + ", .const_value = " + RuntimeStringPointer(variable.constantStringLiteralId) + ", .reflection_wrapper = 0 },~n"
				Continue
			End If
			If variable.declarationKind = IR_DEBUG_DECL_GLOBAL Then
				Local globalAddress:String = SymbolName(variable.symbolId, variable.name)
				result :+ indent + "        { BBDEBUGDECL_GLOBAL, " + CQuoted(variable.name) + ", " + CQuoted(typeTag) + ", .var_address = (void *)&" + globalAddress + ", .reflection_wrapper = 0 },~n"
				Continue
			End If
			Local kind:String = "BBDEBUGDECL_LOCAL"
			If variable.passingMode = PARAMETER_PASS_VAR Then kind = "BBDEBUGDECL_VARPARAM"
			Local address:String = LocalName(variable.symbolId, variable.name)
			If variable.isReceiver Then address = LocalName(variable.symbolId, "self")
			Local addressExpression:String = "&" + address
			If variable.address Then addressExpression = "&(" + EmitExpression(variable.address) + ")"
			Local normalizedType:String = variable.semanticType.Trim().ToLower()
			If Not variable.address And variable.isReceiver And (structTypes.Contains(normalizedType) Or importedStructTypes.Contains(normalizedType)) Then addressExpression = address
			If variable.passingMode = PARAMETER_PASS_VAR Then typeTag = "&" + typeTag
			result :+ indent + "        { " + kind + ", " + CQuoted(variable.name) + ", " + CQuoted(typeTag) + ", .var_address = " + addressExpression + ", .reflection_wrapper = 0 },~n"
		Next
		result :+ indent + "        { BBDEBUGDECL_END, 0, 0, .var_address = 0, .reflection_wrapper = 0 }~n"
		result :+ indent + "    }~n" + indent + "};~n"
		result :+ indent + "bbOnDebugEnterScope((BBDebugScope *)&bmx_debug_scope);~n"
		Return result
	End Method

	Method DebugVariableTypeTag:String(variable:TCompilerIrDebugVariable)
		If Not variable Then Return "?"
		If variable.arrayCallableReturnType.length Then
			Return ArrayCallableDebugTypeTag(variable.arrayCallableReturnType, variable.arrayCallableParameters, variable.arrayCallableRank, variable.arrayCallableCallingConvention)
		End If
		If variable.callableReturnType.length Then
			Return CallableDebugTypeTag(variable.callableReturnType, variable.callableParameters, variable.callableCallingConvention)
		End If
		Return DebugTypeTag(variable.semanticType)
	End Method

	Method EmitDebugLocalDeclarations:String(block:TCompilerIrBlock, indent:String)
		If Not DebugEnabled() Or Not block Then Return ""
		Local result:String
		For Local statement:TCompilerIrStatement = EachIn block.statements
			Local variable:TCompilerIrVariableDeclaration = TCompilerIrVariableDeclaration(statement)
			If Not variable Or variable.storage <> "local" Then Continue
			Local name:String = LocalName(variable.symbolId, variable.name)
			localNames.Insert(variable.symbolId, name)
			predeclaredDebugLocals.Insert(variable.symbolId, variable)
			If variable.isStaticArray Then
				result :+ indent + CType(variable.staticArrayElementType, variable.source) + " " + name + "[" + variable.staticArrayLength + "] = {0};~n"
			Else
				' Debug scopes need a stable address. The source declaration owns
				' initialization, including implicit Struct constructor calls.
				Local storageDefault:String = CDefaultValue(variable.semanticType)
				If variable.callableReturnType.length Then storageDefault = CallableSentinel(variable.callableReturnType, variable.callableParameters, variable.source, variable.callableCallingConvention)
				result :+ indent + CVariableDeclaration(variable, name) + " = " + storageDefault + ";~n"
			End If
		Next
		Return result
	End Method

	Method EmitDebugLeaves:String(count:Int, indent:String)
		If Not DebugEnabled() Or count <= 0 Then Return ""
		Local result:String
		For Local index:Int = 0 Until count
			result :+ indent + "bbOnDebugLeaveScope();~n"
		Next
		Return result
	End Method

	Method EmitDebugStatement:String(source:TCompilerSourceLocation, indent:String)
		If Not DebugEnabled() Or Not source Or source.debugSourceId = 0 Then Return ""
		Local name:String = "bmx_debug_stm_" + debugStatementIndex
		debugStatementIndex :+ 1
		Local result:String = indent + "BBDebugStm " + name + " = { " + source.debugSourceId + "ULL, " + source.line + ", " + source.column + " };~n"
		Return result + indent + "bbOnDebugEnterStm(&" + name + ");~n"
	End Method

	Method DebugTypeTag:String(typeName:String)
		typeName = typeName.Trim()
		Local normalized:String = typeName.ToLower()
		Local irEnum:TCompilerIrEnum = TCompilerIrEnum(enumTypes.ValueForKey(normalized))
		If irEnum Then Return "/" + irEnum.name
		If normalized.EndsWith("]") Then
			Local openBracket:Int = typeName.FindLast("[")
			If openBracket >= 0 Then
				Local elementType:String = typeName[..openBracket].Trim()
				If elementType.ToLower().StartsWith("staticarray ") Then elementType = elementType[12..].Trim()
				Local elementTag:String = DebugTypeTag(elementType)
				If elementTag = "?" Then Return "?"
				Return typeName[openBracket..] + elementTag
			End If
		End If
		If normalized.StartsWith("closure<") Then Return ClosureDebugTypeTag(typeName)
		If normalized.EndsWith(" ptr") Then
			Local elementType:String = typeName[..typeName.length - 4].Trim()
			Local elementTag:String = DebugTypeTag(elementType)
			If elementTag = "?" Then Return "?"
			Return "*" + elementTag
		End If
		' Runtime reflection resolves class tags nominally, regardless of
		' whether the class descriptor is owned by this C unit or an imported
		' module.  "#" is the old unsupported extern-type marker and causes
		' Reflection to discard fields such as MaxUnit's imported TMethod slots.
		If importedClassTypes.Contains(normalized) Then Return ":" + typeName
		If interfaceTypes.Contains(normalized) Then
			Local irInterface:TCompilerIrInterface = TCompilerIrInterface(interfaceTypes.ValueForKey(normalized))
			If irInterface And irInterface.isExternInterface Then Return "*#" + typeName
			If irInterface And irInterface.isImported Then Return "*#" + typeName
			Return ":" + typeName
		End If
		If opaqueInterfaceTypes.Contains(normalized) Then Return "*#" + typeName
		If classTypes.Contains(normalized) Then Return ":" + typeName
		If structTypes.Contains(normalized) Or importedStructTypes.Contains(normalized) Then Return "@" + typeName
		Select normalized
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
		Return "?"
	End Method

	Method ClosureDebugTypeTag:String(typeName:String)
		Local text:String = typeName.Trim()
		If Not text.ToLower().StartsWith("closure<") Or Not text.EndsWith(">") Then Return "?"
		Local signature:String = text[8..text.length - 1].Trim()
		Local openParen:Int = TopLevelCallableOpen(signature)
		If openParen < 0 Or Not signature.EndsWith(")") Then Return "?"
		Local returnText:String = signature[..openParen].Trim()
		Local result:String = "!("
		Local parameters:String[] = SplitTopLevelTypes(signature[openParen + 1..signature.length - 1])
		For Local index:Int = 0 Until parameters.length
			If index Then result :+ ","
			Local parameterText:String = parameters[index].Trim()
			Local colon:Int = TopLevelTypeColon(parameterText)
			If colon >= 0 Then parameterText = parameterText[colon + 1..].Trim()
			Local isVar:Int = parameterText.ToLower().EndsWith(" var")
			If isVar Then parameterText = parameterText[..parameterText.length - 4].Trim()
			Local parameterTag:String = DebugTypeTag(parameterText)
			If parameterTag = "?" Then Return "?"
			If isVar Then result :+ "&"
			result :+ parameterTag
		Next
		result :+ ")"
		If returnText.length Then
			Local returnTag:String = DebugTypeTag(returnText)
			If returnTag = "?" Then Return "?"
			result :+ returnTag
		End If
		Return result
	End Method

	Function TopLevelCallableOpen:Int(text:String)
		Local angleDepth:Int
		Local bracketDepth:Int
		For Local index:Int = 0 Until text.length
			Select text[index]
				Case Asc("<") angleDepth :+ 1
				Case Asc(">") angleDepth :- 1
				Case Asc("[") bracketDepth :+ 1
				Case Asc("]") bracketDepth :- 1
				Case Asc("(")
					If angleDepth = 0 And bracketDepth = 0 Then Return index
			End Select
		Next
		Return -1
	End Function

	Function TopLevelTypeColon:Int(text:String)
		Local angleDepth:Int
		Local parenDepth:Int
		Local bracketDepth:Int
		For Local index:Int = 0 Until text.length
			Select text[index]
				Case Asc("<") angleDepth :+ 1
				Case Asc(">") angleDepth :- 1
				Case Asc("(") parenDepth :+ 1
				Case Asc(")") parenDepth :- 1
				Case Asc("[") bracketDepth :+ 1
				Case Asc("]") bracketDepth :- 1
				Case Asc(":")
					If angleDepth = 0 And parenDepth = 0 And bracketDepth = 0 Then Return index
			End Select
		Next
		Return -1
	End Function

	Function SplitTopLevelTypes:String[](text:String)
		Local result:String[]
		If Not text.Trim().length Then Return result
		Local start:Int
		Local angleDepth:Int
		Local parenDepth:Int
		Local bracketDepth:Int
		For Local index:Int = 0 To text.length
			Local separator:Int = index = text.length
			If Not separator Then
				Select text[index]
					Case Asc("<") angleDepth :+ 1
					Case Asc(">") angleDepth :- 1
					Case Asc("(") parenDepth :+ 1
					Case Asc(")") parenDepth :- 1
					Case Asc("[") bracketDepth :+ 1
					Case Asc("]") bracketDepth :- 1
					Case Asc(",") separator = angleDepth = 0 And parenDepth = 0 And bracketDepth = 0
				End Select
			End If
			If separator Then
				result :+ [text[start..index].Trim()]
				start = index + 1
			End If
		Next
		Return result
	End Function

	Method EmitStructConstructorPrologue:String(routine:TCompilerIrFunction, receiverName:String, indent:String)
		If Not routine Or Not routine.chainedConstructorFunctionId.length Then Return ""
		Local chained:TCompilerIrFunction = FunctionById(routine.chainedConstructorFunctionId)
		If Not chained Or chained.ownerStructId <> routine.ownerStructId Then
			AddDiagnostic("BMXC2069", TBccMessages.CBackendStructConstructorChainTargetOutsideLayout(), routine.source)
			Return ""
		End If
		Local irStruct:TCompilerIrStruct = StructById(routine.ownerStructId)
		Local result:String = indent + FunctionName(chained.functionId) + "((struct " + StructName(irStruct.structId) + " *)" + receiverName
		For Local argument:TCompilerIrExpression = EachIn routine.chainedConstructorArguments
			result :+ ", " + EmitExpression(argument)
		Next
		Return result + ");~n"
	End Method

	Method EmitConstructorPrologue:String(irClass:TCompilerIrClass, receiverName:String, routine:TCompilerIrFunction, indent:String)
		If Not irClass Then Return ""
		If EmbeddedObjectTypes() Then Return EmitEmbeddedConstructorPrologue(irClass, receiverName, routine, indent)
		localNames.Insert("self", receiverName)
		Local result:String
		If routine And routine.chainedImportedConstructorId.length Then
			Local importedConstructor:TCompilerIrImportedConstructor = ImportedConstructorById(routine.chainedImportedConstructorId)
			Local importedOwner:TCompilerIrImportedClass
			If importedConstructor Then importedOwner = ImportedClassById(importedConstructor.declaringImportedClassId)
			If Not importedConstructor Or Not importedOwner Or Not importedConstructor.implementationAbiName.length Then
				AddDiagnostic("BMXC2069", TBccMessages.CBackendImportedConstructorChainImplementationMissing(), routine.source)
			Else
				' An inherited ordinary initializer builds the layout itself. Other
				' generic constructors need the runtime ctor before their body runs.
				If importedOwner.isGenericSpecialization And Not importedConstructor.initializesLayout Then result :+ indent + importedOwner.abiName + ".ctor((BBOBJECT)" + receiverName + ");~n"
				result :+ indent + importedConstructor.implementationAbiName + "((struct " + importedOwner.abiName + "_obj *)" + receiverName
				For Local argument:TCompilerIrExpression = EachIn routine.chainedConstructorArguments
					result :+ ", " + EmitExpression(argument)
				Next
				result :+ ");~n"
			End If
		Else If routine And routine.chainedConstructorFunctionId.length Then
			Local chained:TCompilerIrFunction = FunctionById(routine.chainedConstructorFunctionId)
			Local chainedOwner:TCompilerIrClass
			If chained Then chainedOwner = ClassById(chained.ownerClassId)
			result :+ indent + FunctionName(routine.chainedConstructorFunctionId) + "((struct " + ObjectName(chainedOwner.classId) + " *)" + receiverName
			For Local argument:TCompilerIrExpression = EachIn routine.chainedConstructorArguments
				result :+ ", " + EmitExpression(argument)
			Next
			result :+ ");~n"
			If routine.constructorChainKind = IR_CONSTRUCTOR_CHAIN_SAME_TYPE Then
				result :+ indent + receiverName + "->clas = &" + DescriptorName(irClass.classId) + ";~n"
				Return result
			End If
		Else If irClass.baseClassId.length Then
			Local baseClass:TCompilerIrClass = ClassById(irClass.baseClassId)
			Local baseConstructorName:String = ConstructorName(baseClass.classId)
			If baseClass.defaultConstructorFunctionId.length Then baseConstructorName = FunctionName(baseClass.defaultConstructorFunctionId)
			result :+ indent + baseConstructorName + "((struct " + ObjectName(baseClass.classId) + " *)" + receiverName + ");~n"
		Else If irClass.baseImportedClassId.length Then
			Local importedBase:TCompilerIrImportedClass = ImportedClassById(irClass.baseImportedClassId)
			If importedBase Then result :+ EmitImportedBaseDefaultConstructor(importedBase, receiverName, indent)
		Else
			result :+ indent + "bbObjectCtor((BBOBJECT)" + receiverName + ");~n"
		End If
		result :+ indent + receiverName + "->clas = &" + DescriptorName(irClass.classId) + ";~n"
		For Local index:Int = irClass.declaredFieldStart Until irClass.declaredFieldStart + irClass.declaredFieldCount
			Local irField:TCompilerIrClassField = irClass.fields[index]
			If irField.isStaticArray Then
				Local elementInitializer:String = CDefaultValue(irField.staticArrayElementType)
				If irField.staticArrayStructId.length Or irField.staticArrayImportedStructId.length Then
					Local helperName:String = ClassFieldStaticArrayDefaultHelperName(irField)
					If helperName.length Then
						elementInitializer = helperName + "()"
					Else
						AddDiagnostic("BMXC2074", TBccMessages.CBackendStaticArrayTypeFieldDefaultHelperMissing(irField.name), irField.source)
					End If
				End If
				Local staticIndex:String = "bmx_static_field_init_" + SafeIdentifier(irField.fieldId)
				result :+ indent + "for (BBUINT " + staticIndex + " = 0; " + staticIndex + " < (BBUINT)" + irField.staticArrayLength + "; " + staticIndex + " = " + staticIndex + " + 1) {~n"
				result :+ indent + "    " + receiverName + "->" + FieldName(irField.declaringClassId, irField.fieldId) + "[" + staticIndex + "] = " + elementInitializer + ";~n"
				result :+ indent + "}~n"
				Continue
			End If
			Local initializer:String = CDefaultValue(irField.semanticType)
			If irField.initializer Then
				initializer = EmitExpression(irField.initializer)
			Else If structTypes.Contains(irField.semanticType.ToLower()) Or importedStructTypes.Contains(irField.semanticType.ToLower()) Then
				Local helperName:String = StructDefaultHelperName(irField.semanticType)
				If helperName.length Then
					initializer = helperName + "()"
				Else
					AddDiagnostic("BMXC2070", TBccMessages.CBackendStructFieldDefaultHelperMissing(irField.name), irField.source)
				End If
			End If
			result :+ indent + receiverName + "->" + FieldName(irField.declaringClassId, irField.fieldId) + " = " + initializer + ";~n"
		Next
		Return result
	End Method

	Method EmitImportedBaseDefaultConstructor:String(importedBase:TCompilerIrImportedClass, receiverName:String, indent:String)
		Local explicitDefault:TCompilerIrImportedConstructor
		If importedBase.isGenericSpecialization Then
			' The specialization's descriptor ctor initializes fields. A source
			' New() body, when present, lives in a separate initializer.
			For Local candidate:TCompilerIrImportedConstructor = EachIn importedBase.constructors
				If Not candidate.parameters.length And candidate.implementationAbiName.length Then
					explicitDefault = candidate
					Exit
				End If
			Next
		End If
		Local result:String
		Local receiver:String = "((struct " + importedBase.abiName + "_obj *)" + receiverName + ")"
		If EmbeddedObjectTypes() Then
			result = indent + EmbeddedBaseInitializerAbiName(importedBase.abiName) + receiver + ";~n"
		Else If Not explicitDefault Or Not explicitDefault.initializesLayout Then
			result = indent + importedBase.abiName + ".ctor((BBOBJECT)" + receiverName + ");~n"
		End If
		If explicitDefault Then result :+ indent + explicitDefault.implementationAbiName + receiver + ";~n"
		Return result
	End Method

	Method EmitEmbeddedConstructorPrologue:String(irClass:TCompilerIrClass, receiverName:String, routine:TCompilerIrFunction, indent:String)
		If Not irClass Then Return ""
		localNames.Insert("self", receiverName)
		Local result:String
		If routine And routine.chainedConstructorFunctionId.length Then
			Local chained:TCompilerIrFunction = FunctionById(routine.chainedConstructorFunctionId)
			If Not chained Or (chained.ownerClassId <> irClass.classId And chained.ownerClassId <> irClass.baseClassId) Then
				AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoObjectConstructorChainTargetOutsideHierarchy(), routine.source)
				Return result
			End If
			Local chainedReceiver:String = receiverName
			Local chainedOwner:TCompilerIrClass = ClassById(chained.ownerClassId)
			If chainedOwner Then chainedReceiver = "(struct " + ObjectName(chainedOwner.classId) + " *)" + receiverName
			result :+ indent + FunctionName(chained.functionId) + "(" + chainedReceiver
			For Local argument:TCompilerIrExpression = EachIn routine.chainedConstructorArguments
				result :+ ", " + EmitExpression(argument)
			Next
			result :+ ");~n"
			If routine.constructorChainKind = IR_CONSTRUCTOR_CHAIN_SAME_TYPE Then Return result
		End If
		If routine And routine.chainedImportedConstructorId.length Then
			Local importedConstructor:TCompilerIrImportedConstructor = ImportedConstructorById(routine.chainedImportedConstructorId)
			Local importedOwner:TCompilerIrImportedClass
			If importedConstructor Then importedOwner = ImportedClassById(importedConstructor.declaringImportedClassId)
			If Not importedConstructor Or Not importedOwner Or Not importedConstructor.implementationAbiName.length Then
				AddDiagnostic("BMXC2029", TBccMessages.CBackendPicoImportedConstructorChainImplementationMissing(), routine.source)
				Return result
			End If
			If importedOwner.isGenericSpecialization Then result :+ indent + EmbeddedBaseInitializerAbiName(importedOwner.abiName) + "((struct " + importedOwner.abiName + "_obj *)" + receiverName + ");~n"
			result :+ indent + importedConstructor.implementationAbiName + "((struct " + importedOwner.abiName + "_obj *)" + receiverName
			For Local argument:TCompilerIrExpression = EachIn routine.chainedConstructorArguments
				result :+ ", " + EmitExpression(argument)
			Next
			result :+ ");~n"
		End If
		If (Not routine Or Not routine.chainedConstructorFunctionId.length) And irClass.baseClassId.length Then
			Local baseClass:TCompilerIrClass = ClassById(irClass.baseClassId)
			Local baseConstructor:String = ConstructorName(baseClass.classId)
			If baseClass.defaultConstructorFunctionId.length Then baseConstructor = FunctionName(baseClass.defaultConstructorFunctionId)
			result :+ indent + baseConstructor + "((struct " + ObjectName(baseClass.classId) + " *)" + receiverName + ");~n"
		End If
		If (Not routine Or (Not routine.chainedConstructorFunctionId.length And Not routine.chainedImportedConstructorId.length)) And irClass.baseImportedClassId.length Then
			Local importedBase:TCompilerIrImportedClass = ImportedClassById(irClass.baseImportedClassId)
			If importedBase Then result :+ EmitImportedBaseDefaultConstructor(importedBase, receiverName, indent)
		End If
		For Local index:Int = irClass.declaredFieldStart Until irClass.declaredFieldStart + irClass.declaredFieldCount
			Local irField:TCompilerIrClassField = irClass.fields[index]
			If irField.isStaticArray Then
				Local elementInitializer:String = CDefaultValue(irField.staticArrayElementType)
				If irField.staticArrayStructId.length Or irField.staticArrayImportedStructId.length Then
					Local staticHelper:String = ClassFieldStaticArrayDefaultHelperName(irField)
					If Not staticHelper.length Then
						AddDiagnostic("BMXC2074", TBccMessages.CBackendStaticArrayTypeFieldDefaultHelperMissing(irField.name), irField.source)
						Continue
					End If
					elementInitializer = staticHelper + "()"
				End If
				Local staticIndex:String = "bmx_embedded_static_field_init_" + SafeIdentifier(irField.fieldId)
				result :+ indent + "for (uint32_t " + staticIndex + " = 0; " + staticIndex + " < (uint32_t)" + irField.staticArrayLength + "; " + staticIndex + " = " + staticIndex + " + 1) {~n"
				result :+ indent + "    " + receiverName + "->" + FieldName(irField.declaringClassId, irField.fieldId) + "[" + staticIndex + "] = " + elementInitializer + ";~n"
				result :+ indent + "}~n"
				Continue
			End If
			If Not irField.callableReturnType.length And Not EmbeddedObjectFieldSupported(irField.semanticType) Then Continue
			Local initializer:String = CDefaultValue(irField.semanticType)
			If irField.initializer Then initializer = EmitExpression(irField.initializer)
			If Not irField.initializer And structTypes.Contains(irField.semanticType.ToLower()) Then
				Local helperName:String = StructDefaultHelperName(irField.semanticType)
				If helperName.length Then initializer = helperName + "()"
			End If
			result :+ indent + receiverName + "->" + FieldName(irField.declaringClassId, irField.fieldId) + " = " + initializer + ";~n"
		Next
		Return result
	End Method

	Method ClassFieldStaticArrayDefaultHelperName:String(irField:TCompilerIrClassField)
		If irField.staticArrayStructId.length Then
			Local elementStruct:TCompilerIrStruct = StructById(irField.staticArrayStructId)
			If Not elementStruct Then Return ""
			Local helperName:String = StructNewHelperName(elementStruct.structId, "")
			For Local functionId:String = EachIn elementStruct.constructorFunctionIds
				Local constructor:TCompilerIrFunction = FunctionById(functionId)
				If constructor And Not constructor.parameters.length Then
					helperName = StructNewHelperName(elementStruct.structId, constructor.functionId)
					Exit
				End If
			Next
			Return helperName
		End If
		If irField.staticArrayImportedStructId.length Then
			Local importedStruct:TCompilerIrImportedStruct = TCompilerIrImportedStruct(importedStructsById.ValueForKey(irField.staticArrayImportedStructId))
			Return ImportedStructDefaultHelperName(importedStruct)
		End If
		Return ""
	End Method

	Method EffectiveDestructorName:String(irClass:TCompilerIrClass)
		If Not irClass Then Return "bbObjectDtor"
		If irClass.destructorFunctionId.length Then Return FunctionName(irClass.destructorFunctionId)
		If irClass.baseClassId.length Then Return EffectiveDestructorName(ClassById(irClass.baseClassId))
		If irClass.baseImportedClassId.length Then
			Local importedBase:TCompilerIrImportedClass = ImportedClassById(irClass.baseImportedClassId)
			If importedBase And importedBase.destructorFunctionId.length Then Return FunctionName(importedBase.destructorFunctionId)
		End If
		Return "bbObjectDtor"
	End Method

	Method EffectiveDestructorReceiverType:String(irClass:TCompilerIrClass)
		If Not irClass Then Return "BBOBJECT"
		If irClass.destructorFunctionId.length Then Return "struct " + ObjectName(irClass.classId) + " *"
		If irClass.baseClassId.length Then Return EffectiveDestructorReceiverType(ClassById(irClass.baseClassId))
		If irClass.baseImportedClassId.length Then
			Local importedBase:TCompilerIrImportedClass = ImportedClassById(irClass.baseImportedClassId)
			If importedBase And importedBase.destructorFunctionId.length Then Return ImportedDestructorReceiverType(importedBase)
		End If
		Return "BBOBJECT"
	End Method

	Method ImportedDestructorReceiverType:String(importedClass:TCompilerIrImportedClass)
		If Not importedClass Then Return "BBOBJECT"
		If importedClass.destructorFunctionId.length Then
			Local importedDestructor:TCompilerIrImportedMethod = ImportedMethodById(importedClass.destructorFunctionId)
			If importedDestructor And importedDestructor.declaringImportedClassId.length Then
				Local declaringClass:TCompilerIrImportedClass = ImportedClassById(importedDestructor.declaringImportedClassId)
				If declaringClass Then Return "struct " + declaringClass.abiName + "_obj *"
			End If
		End If
		Return "struct " + importedClass.abiName + "_obj *"
	End Method

	Method EmitObjectNewHelper:String(routine:TCompilerIrFunction)
		Local irClass:TCompilerIrClass = ClassById(routine.ownerClassId)
		If Not irClass Then Return ""
		Local objectType:String = "struct " + ObjectName(irClass.classId) + " *"
		Local result:String = EmitObjectNewHelperPrototype(routine)
		result :+ " {~n"
		Local allocator:String = "bbObjectAtomicNewNC"
		If irClass.hasManagedFields Then allocator = "bbObjectNewNC"
		result :+ "    " + objectType + "o = (" + objectType + ")" + allocator + "(clas);~n"
		result :+ "    " + FunctionName(routine.functionId) + "(o"
		For Local parameter:TCompilerIrParameter = EachIn routine.parameters
			result :+ ", " + LocalName(parameter.symbolId, parameter.name)
		Next
		result :+ ");~n    return o;~n}~n"
		Return result
	End Method

	Method EmitObjectNewHelperPrototype:String(routine:TCompilerIrFunction)
		Local irClass:TCompilerIrClass = ClassById(routine.ownerClassId)
		If Not irClass Then Return ""
		Local result:String = "struct " + ObjectName(irClass.classId) + " * " + ObjectNewHelperName(routine.functionId) + "("
		If Not EmbeddedObjectTypes() Then result :+ "BBClass *clas"
		For Local parameter:TCompilerIrParameter = EachIn routine.parameters
			If result[result.length - 1] <> Asc("(") Then result :+ ", "
			result :+ CParameterDeclaration(parameter, LocalName(parameter.symbolId, parameter.name), routine.source)
		Next
		Return result + ")"
	End Method

	Method EmitBlockContents:String(block:TCompilerIrBlock, indent:String, includeDebugScope:Int = True)
		If Not block Then
			AddDiagnostic("BMXC2001", TBccMessages.CBackendIrFunctionBodyUnavailable(), Null)
			Return ""
		End If
		Local result:String
		Local hasDebugScope:Int = DebugEnabled() And includeDebugScope And block.debugScope
		If hasDebugScope Then
			result :+ EmitDebugLocalDeclarations(block, indent)
			debugScopeDepth :+ 1
			result :+ EmitDebugScope(block.debugScope, indent)
		End If
		For Local statement:TCompilerIrStatement = EachIn block.statements
			result :+ EmitStatement(statement, indent)
		Next
		If hasDebugScope Then
			result :+ indent + "bbOnDebugLeaveScope();~n"
			debugScopeDepth :- 1
		End If
		Return result
	End Method

	Method EmitStatement:String(statement:TCompilerIrStatement, indent:String)
		Local lineDirective:String = EmitGdbLineDirective(statement.source, indent)
		Local debugStatement:String = EmitDebugStatement(statement.source, indent)
		Local coverageStatement:String = EmitCoveragePoint(statement, indent)
		Local firstTemporary:Int = temporaryOrder.length
		If TCompilerIrVariableDeclaration(statement) Or TCompilerIrAssignment(statement) Or TCompilerIrExpressionStatement(statement) Then
			Local previousScope:TCompilerCNativeStringScope = nativeStringScope
			nativeStringScope = New TCompilerCNativeStringScope
			Local body:String = EmitStatementBody(statement, indent)
			Local statementScope:TCompilerCNativeStringScope = nativeStringScope
			nativeStringScope = previousScope
			Return lineDirective + debugStatement + coverageStatement + EmitNativeStringPrelude(statementScope, indent) + body + EmitNativeStringCleanup(statementScope, indent) + EmitEmbeddedManagedTemporaryCleanup(firstTemporary, indent)
		End If
		Local body:String = EmitStatementBody(statement, indent)
		If TCompilerIrIf(statement) Or TCompilerIrWhile(statement) Or TCompilerIrRepeat(statement) Or TCompilerIrSelect(statement) Then Return lineDirective + debugStatement + coverageStatement + body
		Return lineDirective + debugStatement + coverageStatement + body + EmitEmbeddedManagedTemporaryCleanup(firstTemporary, indent)
	End Method

	Method EmitGdbGeneratedLineReset:String(indent:String = "")
		If Not currentModule Or Not currentModule.gdbDebug Then Return ""
		Return indent + "#line 1 ~q<bcc-generated>~q~n"
	End Method

	Method AcquireStatementOutput:TStringBuilder()
		If statementOutputDepth = statementOutputBuilders.length Then
			statementOutputBuilders :+ [New TStringBuilder(1024)]
		End If
		Local result:TStringBuilder = statementOutputBuilders[statementOutputDepth]
		statementOutputDepth :+ 1
		result.SetLength(0)
		Return result
	End Method

	Method CompleteStatementOutput:String(result:TStringBuilder, suffix:String = "")
		If suffix.length Then result.Append(suffix)
		Local value:String = result.ToString()
		statementOutputDepth :- 1
		Return value
	End Method

	Method EmitStatementBody:String(statement:TCompilerIrStatement, indent:String)
		Local result:TStringBuilder = AcquireStatementOutput()
		Local variable:TCompilerIrVariableDeclaration = TCompilerIrVariableDeclaration(statement)
		If variable Then
			If currentModule.targetPlatform = "esp32" And LpShared(variable) Then Return CompleteStatementOutput(result, "")
			If variable.storage = "local" And variable.isStaticArray Then stableStaticArraySymbols.Insert(variable.symbolId, variable)
			If variable.storage = "constant" And currentIsMain Then Return CompleteStatementOutput(result, "")
			If variable.storage = "global" And currentIsMain Then
				If currentModule.targetPlatform = "esp32ulp" And Not variable.hasExplicitInitializer Then
					Local retainedType:String = variable.semanticType.ToLower()
					If variable.isStaticArray Then retainedType = variable.staticArrayElementType.ToLower()
					Select retainedType
						Case "byte", "short", "int", "uint", "longint", "ulongint", "size_t"
							Return CompleteStatementOutput(result, "")
					End Select
				End If
				If currentModule.targetPlatform = "esp32ulp" Then
					' LP startup enters main() again after each sleep. The loader zeros BSS
					' once; explicit/default aggregate initializers must also run only once.
					Local name:String = SymbolName(variable.symbolId, variable.name)
					Local guard:String = "bmx_lp_init_" + SafeIdentifier(variable.symbolId)
					result.Append(indent + "static uint8_t " + guard + " = 0;~n")
					result.Append(indent + "if (!" + guard + ") {~n")
					result.Append(indent + "    " + guard + " = 1;~n")
					If variable.isStaticArray Then
						result.Append(EmitStaticArrayInitialization(variable, name, indent + "    "))
					Else If variable.initializer Then
						result.Append(indent + "    " + name + " = " + EmitExpression(variable.initializer) + ";~n")
					End If
					Return CompleteStatementOutput(result, indent + "}~n")
				End If
				If variable.isStaticArray Then Return CompleteStatementOutput(result, EmitStaticArrayInitialization(variable, SymbolName(variable.symbolId, variable.name), indent))
				If variable.initializer Then Return CompleteStatementOutput(result, indent + SymbolName(variable.symbolId, variable.name) + " = " + EmitExpression(variable.initializer) + ";~n")
				Return CompleteStatementOutput(result, "")
			End If
			If variable.storage = "global" Then
				If Not variable.initializer Then Return CompleteStatementOutput(result, "")
				Local globalName:String = SymbolName(variable.symbolId, variable.name)
				Local guardName:String = SafeIdentifier(globalName + "_inited")
				result.Append(indent + "static int " + guardName + " = 0;~n")
				result.Append(indent + "if (!" + guardName + ") {~n")
				result.Append(indent + "    " + guardName + " = 1;~n")
				result.Append(indent + "    " + globalName + " = " + EmitExpression(variable.initializer) + ";~n")
				result.Append(indent + "}~n")
				Return CompleteStatementOutput(result)
			End If
			Local iteratorStorage:String = String(localNames.ValueForKey(variable.symbolId))
			If currentRoutine And currentRoutine.isIteratorMoveNext And iteratorStorage.length Then
				If variable.isStaticArray Then Return CompleteStatementOutput(result, EmitStaticArrayInitialization(variable, iteratorStorage, indent))
				If variable.initializer Then Return CompleteStatementOutput(result, indent + iteratorStorage + " = " + EmitExpression(variable.initializer) + ";~n")
				Return CompleteStatementOutput(result, indent + iteratorStorage + " = " + CDefaultValue(variable.semanticType) + ";~n")
			End If
			Local name:String = LocalName(variable.symbolId, variable.name)
			localNames.Insert(variable.symbolId, name)
			If RegisterEmbeddedRootLocal(variable) Then
				If variable.isStaticArray Then Return CompleteStatementOutput(result, EmitStaticArrayInitialization(variable, name, indent))
				If variable.initializer Then Return CompleteStatementOutput(result, indent + name + " = " + EmitExpression(variable.initializer) + ";~n")
				Return CompleteStatementOutput(result, indent + name + " = " + CDefaultValue(variable.semanticType) + ";~n")
			End If
			If DebugEnabled() And predeclaredDebugLocals.Contains(variable.symbolId) Then
				If variable.isStaticArray Then Return CompleteStatementOutput(result, EmitStaticArrayInitialization(variable, name, indent))
				If variable.initializer Then Return CompleteStatementOutput(result, indent + name + " = " + EmitExpression(variable.initializer) + ";~n")
				Return CompleteStatementOutput(result, "")
			End If
			If variable.isStaticArray Then
				Local storagePrefix:String
				If variable.storage = "global" Then storagePrefix = "static "
				result.Append(indent + storagePrefix + CType(variable.staticArrayElementType, variable.source) + " " + name + "[" + variable.staticArrayLength + "] = {0};~n")
				result.Append(EmitStaticArrayInitialization(variable, name, indent))
				Return CompleteStatementOutput(result)
			End If
			Local storagePrefix:String
			If variable.storage = "global" Then storagePrefix = "static "
			result.Append(indent + storagePrefix + CVariableDeclaration(variable, name))
			If variable.initializer Then result.Append(" = " + EmitExpression(variable.initializer))
			Return CompleteStatementOutput(result, ";~n")
		End If
		Local assignment:TCompilerIrAssignment = TCompilerIrAssignment(statement)
		If assignment Then Return CompleteStatementOutput(result, EmitAssignment(assignment, indent))
		Local expressionStatement:TCompilerIrExpressionStatement = TCompilerIrExpressionStatement(statement)
		If expressionStatement Then Return CompleteStatementOutput(result, indent + "(void)" + EmitExpression(expressionStatement.expression) + ";~n")
		Local returned:TCompilerIrReturn = TCompilerIrReturn(statement)
		If returned Then
			If currentRoutine And currentRoutine.isIteratorMoveNext Then
				If returned.cleanupSteps.length Then result.Append(EmitCleanupSteps(returned.cleanupSteps, indent))
				result.Append(indent + IteratorFieldExpression(currentIteratorFactory.iteratorStateFieldId) + " = -1;~n")
				If currentIteratorFactory.iteratorOwnedResources.length Then
					result.Append(indent + "bbExLeave();~n")
					If DebugEnabled() Then result.Append(indent + "bbOnDebugPopExState();~n")
				End If
				Return CompleteStatementOutput(result, indent + "return 0;~n")
			End If
			If returned.cleanupSteps.length Then Return CompleteStatementOutput(result, EmitCleanupReturn(returned, indent))
			Local leaveScope:String = EmitDebugLeaves(debugScopeDepth, indent)
			If currentIsMain And Not returned.expression Then Return CompleteStatementOutput(result, leaveScope + EmitEmbeddedRootFrameLeave(indent) + indent + "return 0;~n")
			If returned.expression Then
				Local capturedReturn:TCompilerCCapturedExpression = CaptureExpression(returned.expression)
				If currentEmbeddedRootFrame Then
					Local picoReturnName:String = "bmx_embedded_return_" + nextCleanupReturnId
					nextCleanupReturnId :+ 1
					result.Append(EmitNativeStringPrelude(capturedReturn.nativeStrings, indent))
					result.Append(indent + ReturnDeclaration(picoReturnName, returned.source) + " = " + capturedReturn.expression + ";~n")
					result.Append(EmitNativeStringCleanup(capturedReturn.nativeStrings, indent))
					Return CompleteStatementOutput(result, leaveScope + EmitEmbeddedRootFrameLeave(indent) + indent + "return " + picoReturnName + ";~n")
				End If
				If capturedReturn.nativeStrings.names.length Then
					Local returnName:String = "bmx_native_return_" + nextCleanupReturnId
					nextCleanupReturnId :+ 1
					result.Append(EmitNativeStringPrelude(capturedReturn.nativeStrings, indent))
					result.Append(indent + ReturnDeclaration(returnName, returned.source) + " = " + capturedReturn.expression + ";~n")
					result.Append(EmitNativeStringCleanup(capturedReturn.nativeStrings, indent))
					Return CompleteStatementOutput(result, leaveScope + EmitEmbeddedRootFrameLeave(indent) + indent + "return " + returnName + ";~n")
				End If
				Return CompleteStatementOutput(result, leaveScope + EmitEmbeddedRootFrameLeave(indent) + indent + "return " + capturedReturn.expression + ";~n")
			End If
			If currentReturnType.ToLower() <> "void" Then Return CompleteStatementOutput(result, leaveScope + EmitEmbeddedRootFrameLeave(indent) + indent + "return " + CurrentReturnDefault(returned.source) + ";~n")
			Return CompleteStatementOutput(result, leaveScope + EmitEmbeddedRootFrameLeave(indent) + indent + "return;~n")
		End If
		Local yielded:TCompilerIrYield = TCompilerIrYield(statement)
		If yielded Then
			If Not currentRoutine Or Not currentRoutine.isIteratorMoveNext Or Not currentIteratorFactory Then
				AddDiagnostic("BMXC2095", TBccMessages.CBackendYieldOutsideIteratorMoveNext(), yielded.source)
				Return CompleteStatementOutput(result, "")
			End If
			Local stateExpression:String = IteratorFieldExpression(currentIteratorFactory.iteratorStateFieldId)
			Local currentExpression:String = IteratorFieldExpression(currentIteratorFactory.iteratorCurrentFieldId)
			result.Append(indent + currentExpression + " = " + EmitExpression(yielded.expression) + ";~n")
			result.Append(indent + stateExpression + " = " + yielded.resumeState + ";~n")
			For Local frameIndex:Int = 0 Until yielded.exceptionFrameDepth
				result.Append(indent + "bbExLeave();~n")
				If DebugEnabled() Then result.Append(indent + "bbOnDebugPopExState();~n")
			Next
			If currentIteratorFactory.iteratorOwnedResources.length Then
				result.Append(indent + "bbExLeave();~n")
				If DebugEnabled() Then result.Append(indent + "bbOnDebugPopExState();~n")
			End If
			result.Append(indent + "return 1;~n")
			Return CompleteStatementOutput(result, indent + "bmx_iterator_resume_" + yielded.resumeState + ": ;~n")
		End If
		Local thrown:TCompilerIrThrow = TCompilerIrThrow(statement)
		If thrown Then
			If EmbeddedObjectTypes() Then
				Local throwType:String = thrown.expression.semanticType.Trim().ToLower()
				If throwType = "string" Then
					Return CompleteStatementOutput(result, indent + "bmx_embedded_exception_throw(bmx_embedded_exception_string(" + EmitExpression(thrown.expression) + "));~n")
				End If
				If EmbeddedArrayStorageType(throwType) Then
					Return CompleteStatementOutput(result, indent + "bmx_embedded_exception_throw(bmx_embedded_exception_array(" + EmitExpression(thrown.expression) + "));~n")
				End If
				If Not EmbeddedObjectStorageType(throwType) Then
					AddDiagnostic("BMXC2100", TBccMessages.CBackendPicoThrowTypeUnsupported(thrown.expression.semanticType), thrown.source)
					Return CompleteStatementOutput(result, "")
				End If
				Return CompleteStatementOutput(result, indent + "bmx_embedded_exception_throw(bmx_embedded_exception_object((BMXEmbeddedObject *)" + EmitExpression(thrown.expression) + "));~n")
			End If
			Local capturedThrow:TCompilerCCapturedExpression = CaptureExpression(thrown.expression)
			If capturedThrow.nativeStrings.names.length Then
				Local throwName:String = "bmx_native_throw_" + nextNativeStringId
				nextNativeStringId :+ 1
				result.Append(EmitNativeStringPrelude(capturedThrow.nativeStrings, indent))
				result.Append(indent + "BBOBJECT " + throwName + " = (BBOBJECT)" + capturedThrow.expression + ";~n")
				result.Append(EmitNativeStringCleanup(capturedThrow.nativeStrings, indent))
				Return CompleteStatementOutput(result, indent + "bbExThrow((BBObject *)" + throwName + ");~n")
			End If
			Return CompleteStatementOutput(result, indent + "bbExThrow((BBObject *)" + capturedThrow.expression + ");~n")
		End If
		Local applicationEnd:TCompilerIrApplicationEnd = TCompilerIrApplicationEnd(statement)
		If applicationEnd Then Return CompleteStatementOutput(result, indent + "bbEnd();~n")
		Local released:TCompilerIrRelease = TCompilerIrRelease(statement)
		If released Then
			If Not runtimeTypes Then
				AddDiagnostic("BMXC2079", TBccMessages.CBackendReleaseRequiresRuntimeBackend(), released.source)
				Return CompleteStatementOutput(result, "")
			End If
			Return CompleteStatementOutput(result, indent + "bbHandleRelease((size_t)(" + EmitExpression(released.expression) + "));~n")
		End If
		Local asserted:TCompilerIrAssert = TCompilerIrAssert(statement)
		If asserted Then
			Local capturedAssert:TCompilerCCapturedExpression = CaptureExpression(asserted.condition, True)
			result.Append(EmitNativeStringPrelude(capturedAssert.nativeStrings, indent))
			Local assertCondition:String = capturedAssert.expression
			If capturedAssert.nativeStrings.names.length Then
				Local assertName:String = "bmx_native_condition_" + nextNativeStringId
				nextNativeStringId :+ 1
				result.Append(indent + "BBINT " + assertName + " = (BBINT)(" + assertCondition + ");~n")
				result.Append(EmitNativeStringCleanup(capturedAssert.nativeStrings, indent))
				assertCondition = assertName
			End If
			result.Append(indent + "if (!(" + assertCondition + ")) {~n")
			Local capturedMessage:TCompilerCCapturedExpression = CaptureExpression(asserted.message)
			result.Append(EmitNativeStringPrelude(capturedMessage.nativeStrings, indent + "    "))
			If capturedMessage.nativeStrings.names.length Then
				Local messageName:String = "bmx_native_assert_message_" + nextNativeStringId
				nextNativeStringId :+ 1
				result.Append(indent + "    BBSTRING " + messageName + " = " + capturedMessage.expression + ";~n")
				result.Append(EmitNativeStringCleanup(capturedMessage.nativeStrings, indent + "    "))
				result.Append(indent + "    brl_blitz_RuntimeError(" + messageName + ");~n")
			Else
				result.Append(indent + "    brl_blitz_RuntimeError(" + capturedMessage.expression + ");~n")
			End If
			Return CompleteStatementOutput(result, indent + "}~n")
		End If
		Local conditionalIf:TCompilerIrIf = TCompilerIrIf(statement)
		If conditionalIf Then Return CompleteStatementOutput(result, EmitConditionalChain(conditionalIf, -1, indent))
		Local selected:TCompilerIrSelect = TCompilerIrSelect(statement)
		If selected Then
			Local selectorName:String = TemporaryName(selected.selectorTemporaryId)
			Local rootedSelector:String = RegisterEmbeddedScopeTemporary(selected.selectorTemporaryId, selected.selectorType, selected.source)
			If rootedSelector.length Then selectorName = rootedSelector
			localNames.Insert(selected.selectorTemporaryId, selectorName)
			result.Append(indent + "{~n")
			Local firstSelectorTemporary:Int = temporaryOrder.length
			Local capturedSelector:TCompilerCCapturedExpression = CaptureExpression(selected.selector)
			result.Append(EmitNativeStringPrelude(capturedSelector.nativeStrings, indent + "    "))
			If rootedSelector.length Then result.Append(indent + "    " + selectorName + " = " + capturedSelector.expression + ";~n") Else result.Append(indent + "    " + CType(selected.selectorType, selected.source) + " " + selectorName + " = " + capturedSelector.expression + ";~n")
			result.Append(EmitNativeStringCleanup(capturedSelector.nativeStrings, indent + "    "))
			result.Append(EmitEmbeddedManagedTemporaryCleanup(firstSelectorTemporary, indent + "    "))
			If EmbeddedObjectTypes() And currentModule And currentModule.embeddedMulticore Then
				result.Append(EmitEmbeddedSelectCases(selected, selectorName, 0, indent + "    "))
			Else
				For Local caseIndex:Int = 0 Until selected.cases.length
					Local selectedCase:TCompilerIrSelectCase = selected.cases[caseIndex]
					If caseIndex Then result.Append(" else ") Else result.Append(indent + "    ")
					result.Append("if (")
					For Local valueIndex:Int = 0 Until selectedCase.values.length
						If valueIndex Then result.Append(" || ")
						If selected.stringComparison Then
							If EmbeddedStringTypes() Then
								result.Append("bmx_embedded_string_equals(" + selectorName + ", " + EmitExpression(selectedCase.values[valueIndex]) + ") != 0")
							Else
								result.Append("bbStringEquals(" + selectorName + ", " + EmitExpression(selectedCase.values[valueIndex]) + ") == 1")
							End If
						Else If selected.managedIdentityComparison Then
							If EmbeddedObjectTypes() Then
								result.Append("(void *)" + selectorName + " == (void *)" + EmitExpression(selectedCase.values[valueIndex]))
							Else
								result.Append("(BBOBJECT)" + selectorName + " == (BBOBJECT)" + EmitExpression(selectedCase.values[valueIndex]))
							End If
						Else
							result.Append(selectorName + " == " + EmitExpression(selectedCase.values[valueIndex]))
						End If
					Next
					If Not selectedCase.values.length Then result.Append("0")
					result.Append(") {~n")
					result.Append(EmitBlockContents(selectedCase.body, indent + "        "))
					result.Append(indent + "    }")
				Next
				If selected.defaultBody Then
					If selected.cases.length Then result.Append(" else {~n") Else result.Append(indent + "    {~n")
					result.Append(EmitBlockContents(selected.defaultBody, indent + "        "))
					result.Append(indent + "    }")
				End If
				If selected.cases.length Or selected.defaultBody Then result.Append("~n")
			End If
			If rootedSelector.length Then result.Append(indent + "    " + selectorName + " = " + CDefaultValue(selected.selectorType) + ";~n")
			Return CompleteStatementOutput(result, indent + "}~n")
		End If
		Local guarded:TCompilerIrTry = TCompilerIrTry(statement)
		If guarded Then
			If Not runtimeTypes And Not EmbeddedObjectTypes() Then
				AddDiagnostic("BMXC2081", TBccMessages.CBackendTryCatchRequiresRuntimeExceptionBackend(), guarded.source)
				Return CompleteStatementOutput(result, "")
			End If
			If EmbeddedObjectTypes() And currentRoutine And currentRoutine.isIteratorMoveNext And guarded.retainedInIterator Then
				AddDiagnostic("BMXC2102", TBccMessages.CBackendPicoTryAcrossYieldUnsupported(), guarded.source)
				Return CompleteStatementOutput(result, "")
			End If
			If guarded.finallyBody Then Return CompleteStatementOutput(result, EmitTryFinally(guarded, indent))
			Return CompleteStatementOutput(result, EmitTryCatch(guarded, indent))
		End If
		Local usingStatement:TCompilerIrUsing = TCompilerIrUsing(statement)
		If usingStatement Then
			If EmbeddedObjectTypes() Then Return CompleteStatementOutput(result, EmitEmbeddedUsing(usingStatement, indent))
			If Not runtimeTypes Then
				AddDiagnostic("BMXC2082", TBccMessages.CBackendUsingRequiresRuntimeExceptionBackend(), usingStatement.source)
				Return CompleteStatementOutput(result, "")
			End If
			Local exceptionName:String = "bmx_" + SafeIdentifier(usingStatement.usingId) + "_exception"
			Local failedName:String = "bmx_" + SafeIdentifier(usingStatement.usingId) + "_failed"
			Local persistentUsing:Int = currentRoutine And currentRoutine.isIteratorMoveNext And usingStatement.retainedInIterator
			result.Append(indent + "{~n")
			For Local resource:TCompilerIrUsingResource = EachIn usingStatement.resources
				If Not persistentUsing Then result.Append(EmitStatementBody(resource.variable, indent + "    "))
			Next
			RegisterCleanupDebugDepth(usingStatement.resources)
			If Not persistentUsing Then
				result.Append(indent + "    BBOBJECT " + exceptionName + " = (BBOBJECT)&bbNullObject;~n")
				result.Append(indent + "    BBINT " + failedName + " = 0;~n")
				result.Append(indent + "    bbExTry {~n")
				result.Append(indent + "    case 0: {~n")
				If DebugEnabled() Then result.Append(indent + "        bbOnDebugPushExState();~n")
			End If
			Local bodyIndent:String = indent + "        "
			If persistentUsing Then bodyIndent = indent + "    "
			For Local resource:TCompilerIrUsingResource = EachIn usingStatement.resources
				Local resourceName:String = LocalName(resource.variable.symbolId, resource.variable.name)
				If persistentUsing Then resourceName = SymbolName(resource.variable.symbolId, resource.variable.name)
				result.Append(bodyIndent + resourceName + " = " + EmitExpression(resource.initializer) + ";~n")
			Next
			result.Append(EmitBlockContents(usingStatement.body, bodyIndent))
			If persistentUsing Then
				result.Append(EmitUsingCleanup(usingStatement.resources, indent + "    ", True))
			Else
				result.Append(indent + "        bbExLeave();~n")
				If DebugEnabled() Then result.Append(indent + "        bbOnDebugPopExState();~n")
				result.Append(indent + "    } break;~n")
				result.Append(indent + "    case 1: {~n")
				If DebugEnabled() Then result.Append(indent + "        bbOnDebugPopExState();~n")
				result.Append(indent + "        " + exceptionName + " = bbExCatch();~n")
				result.Append(indent + "        " + failedName + " = 1;~n")
				result.Append(indent + "    } break;~n")
				result.Append(indent + "    }~n")
				result.Append(EmitUsingCleanup(usingStatement.resources, indent + "    "))
				result.Append(indent + "    if (" + failedName + ") bbExThrow((BBObject *)" + exceptionName + ");~n")
				If BlockReturnsOnAllPaths(usingStatement.body) Then result.Append(indent + "    bbExThrowCString(~qInvalid Using control-flow state~q);~n")
			End If
			Return CompleteStatementOutput(result, indent + "}~n")
		End If
		Local dataRead:TCompilerIrDataRead = TCompilerIrDataRead(statement)
		If dataRead Then
			If Not runtimeTypes Then
				AddDiagnostic("BMXC2083", TBccMessages.CBackendReadDataRequiresRuntimeBackend(), dataRead.source)
				Return CompleteStatementOutput(result, "")
			End If
			For Local target:TCompilerIrDataReadTarget = EachIn dataRead.targets
				result.Append(indent + "if ((BBSIZET)(bmx_data_offset - bmx_data) >= bmx_data_count) brl_blitz_OutOfDataError();~n")
				result.Append(indent + EmitExpression(target.target) + " = " + DataReadConversionName(target.conversionKind, target.source) + "(bmx_data_offset++);~n")
			Next
			Return CompleteStatementOutput(result, "")
		End If
		Local dataRestore:TCompilerIrDataRestore = TCompilerIrDataRestore(statement)
		If dataRestore Then
			If Not runtimeTypes Then
				AddDiagnostic("BMXC2083", TBccMessages.CBackendRestoreDataRequiresRuntimeBackend(), dataRestore.source)
				Return CompleteStatementOutput(result, "")
			End If
			Return CompleteStatementOutput(result, indent + "bmx_data_offset = &bmx_data[" + dataRestore.itemIndex + "];~n")
		End If
		Local whileStatement:TCompilerIrWhile = TCompilerIrWhile(statement)
		If whileStatement Then
			RegisterLoopDebugDepth(whileStatement.loopId)
			Local firstConditionTemporary:Int = temporaryOrder.length
			Local capturedWhile:TCompilerCCapturedExpression = CaptureExpression(whileStatement.condition, True)
			Local conditionCleanup:String = EmitEmbeddedManagedTemporaryCleanup(firstConditionTemporary, indent + "    ")
			If capturedWhile.nativeStrings.names.length Or conditionCleanup.length Then
				Local conditionName:String = "bmx_native_condition_" + nextNativeStringId
				nextNativeStringId :+ 1
				result.Append(indent + "for (;;) {~n")
				result.Append(EmitNativeStringPrelude(capturedWhile.nativeStrings, indent + "    "))
				Local conditionType:String = "BBINT"
				If EmbeddedObjectTypes() Then conditionType = "int32_t"
				result.Append(indent + "    " + conditionType + " " + conditionName + " = (" + conditionType + ")(" + capturedWhile.expression + ");~n")
				result.Append(EmitNativeStringCleanup(capturedWhile.nativeStrings, indent + "    "))
				result.Append(conditionCleanup)
				result.Append(indent + "    if (!(" + conditionName + ")) break;~n")
			Else
				result.Append(indent + "while (" + capturedWhile.expression + ") {~n")
			End If
			result.Append(EmitEmbeddedGCPoll(indent + "    "))
			result.Append(EmitBlockContents(whileStatement.body, indent + "    "))
			If whileStatement.hasContinue Then result.Append(indent + "    " + LoopContinueLabel(whileStatement.loopId) + ": ;~n")
			result.Append(indent + "}~n")
			If whileStatement.hasExit Then result.Append(indent + LoopExitLabel(whileStatement.loopId) + ": ;~n")
			Return CompleteStatementOutput(result)
		End If
		Local repeatStatement:TCompilerIrRepeat = TCompilerIrRepeat(statement)
		If repeatStatement Then
			RegisterLoopDebugDepth(repeatStatement.loopId)
			Local capturedRepeat:TCompilerCCapturedExpression
			Local firstConditionTemporary:Int = temporaryOrder.length
			If Not repeatStatement.isForever Then capturedRepeat = CaptureExpression(repeatStatement.condition, True)
			Local conditionCleanup:String = EmitEmbeddedManagedTemporaryCleanup(firstConditionTemporary, indent + "    ")
			If repeatStatement.isForever Or (capturedRepeat And capturedRepeat.nativeStrings.names.length) Or conditionCleanup.length Then result.Append(indent + "for (;;) {~n") Else result.Append(indent + "do {~n")
			result.Append(EmitEmbeddedGCPoll(indent + "    "))
			result.Append(EmitBlockContents(repeatStatement.body, indent + "    "))
			If repeatStatement.hasContinue Then result.Append(indent + "    " + LoopContinueLabel(repeatStatement.loopId) + ": ;~n")
			If repeatStatement.isForever Then
				result.Append(indent + "}~n")
			Else If capturedRepeat.nativeStrings.names.length Or conditionCleanup.length Then
				Local conditionName:String = "bmx_native_condition_" + nextNativeStringId
				nextNativeStringId :+ 1
				result.Append(EmitNativeStringPrelude(capturedRepeat.nativeStrings, indent + "    "))
				Local conditionType:String = "BBINT"
				If EmbeddedObjectTypes() Then conditionType = "int32_t"
				result.Append(indent + "    " + conditionType + " " + conditionName + " = (" + conditionType + ")(" + capturedRepeat.expression + ");~n")
				result.Append(EmitNativeStringCleanup(capturedRepeat.nativeStrings, indent + "    "))
				result.Append(conditionCleanup)
				result.Append(indent + "    if (" + conditionName + ") break;~n")
				result.Append(indent + "}~n")
			Else
				result.Append(indent + "} while (!(" + capturedRepeat.expression + "));~n")
			End If
			If repeatStatement.hasExit Then result.Append(indent + LoopExitLabel(repeatStatement.loopId) + ": ;~n")
			Return CompleteStatementOutput(result)
		End If
		Local forStatement:TCompilerIrForRange = TCompilerIrForRange(statement)
		If forStatement Then
			RegisterLoopDebugDepth(forStatement.loopId)
			Local target:String
			Local initialization:String
			If forStatement.declaresVariable Then
				Local name:String = String(localNames.ValueForKey(forStatement.variableSymbolId))
				If Not name.length Then
					name = LocalName(forStatement.variableSymbolId, forStatement.variableName)
					localNames.Insert(forStatement.variableSymbolId, name)
				End If
				target = name
				If currentRoutine And currentRoutine.isIteratorMoveNext Then
					initialization = name + " = " + EmitForRangeValue(forStatement.initialValue, forStatement.variableType, forStatement.source)
				Else
					initialization = CType(forStatement.variableType, forStatement.source) + " " + name + " = " + EmitForRangeValue(forStatement.initialValue, forStatement.variableType, forStatement.source)
				End If
			Else
				target = EmitExpression(forStatement.target)
				initialization = target + " = " + EmitForRangeValue(forStatement.initialValue, forStatement.variableType, forStatement.source)
			End If
			Local comparison:String = "<"
			If forStatement.inclusiveLimit Then comparison = "<="
			If forStatement.descending Then
				comparison = ">"
				If forStatement.inclusiveLimit Then comparison = ">="
			End If
			result.Append(indent + "for (" + initialization + "; " + target + " " + comparison + " " + EmitForRangeValue(forStatement.limit, forStatement.variableType, forStatement.source) + "; " + target + " = " + target + " + " + EmitForRangeValue(forStatement.stepExpression, forStatement.variableType, forStatement.source) + ") {~n")
			result.Append(EmitEmbeddedGCPoll(indent + "    "))
			result.Append(EmitBlockContents(forStatement.body, indent + "    "))
			If forStatement.hasContinue Then result.Append(indent + "    " + LoopContinueLabel(forStatement.loopId) + ": ;~n")
			If forStatement.iterationCopyBack Then result.Append(EmitStatement(forStatement.iterationCopyBack, indent + "    "))
			result.Append(indent + "}~n")
			If forStatement.hasExit Then result.Append(indent + LoopExitLabel(forStatement.loopId) + ": ;~n")
			Return CompleteStatementOutput(result)
		End If
		Local eachStatement:TCompilerIrForEachArray = TCompilerIrForEachArray(statement)
		If eachStatement Then
			RegisterLoopDebugDepth(eachStatement.loopId)
			Local collectionName:String = TemporaryName(eachStatement.collectionTemporaryId)
			Local indexName:String = TemporaryName(eachStatement.indexTemporaryId)
			Local elementName:String = TemporaryName(eachStatement.elementTemporaryId)
			Local persistentEach:Int = currentRoutine And currentRoutine.isIteratorMoveNext And localNames.Contains(eachStatement.collectionTemporaryId)
			Local rootedCollection:String
			If Not persistentEach Then rootedCollection = RegisterEmbeddedScopeTemporary(eachStatement.collectionTemporaryId, eachStatement.collection.semanticType, eachStatement.source)
			If rootedCollection.length Then collectionName = rootedCollection
			Local rootedElement:String
			If rootedCollection.length Then rootedElement = RegisterEmbeddedScopeTemporary(eachStatement.elementTemporaryId, eachStatement.elementType, eachStatement.source)
			If rootedElement.length Then elementName = rootedElement
			Local rootedVariable:Int
			If rootedCollection.length And eachStatement.declaresVariable And EmbeddedGcRootStorageType(eachStatement.variableType) Then
				rootedVariable = RegisterEmbeddedLoopVariable(eachStatement.variableSymbolId, eachStatement.variableName, eachStatement.variableType, eachStatement.source)
			End If
			If rootedCollection.length And Not eachStatement.declaresVariable Then rootedVariable = EmbeddedRootedExistingTarget(eachStatement.target)
			Local safeArrayPoll:Int = rootedCollection.length And (Not EmbeddedGcRootStorageType(eachStatement.elementType) Or rootedElement.length) And (Not EmbeddedGcRootStorageType(eachStatement.variableType) Or rootedVariable)
			If persistentEach Then
				collectionName = String(localNames.ValueForKey(eachStatement.collectionTemporaryId))
				indexName = String(localNames.ValueForKey(eachStatement.indexTemporaryId))
				elementName = String(localNames.ValueForKey(eachStatement.elementTemporaryId))
			Else
				localNames.Insert(eachStatement.collectionTemporaryId, collectionName)
				localNames.Insert(eachStatement.indexTemporaryId, indexName)
			End If
			localNames.Insert(eachStatement.elementTemporaryId, elementName)
			Local element:String
			If EmbeddedArrayTypes() Then
				If Not EmbeddedArrayElementSupported(eachStatement.elementType) Then
					AddDiagnostic("BMXC2028", TBccMessages.CBackendPicoEachInArrayElementTypeUnsupported(eachStatement.elementType), eachStatement.source)
					Return ""
				End If
				Local eachElementType:String = CType(eachStatement.elementType, eachStatement.source)
				element = "(*((" + eachElementType + " *)bmx_embedded_array_element(" + collectionName + ", (int32_t)" + indexName + ", (uint32_t)sizeof(" + eachElementType + "))))"
			Else
				element = "((" + CType(eachStatement.elementType, eachStatement.source) + "*)BBARRAYDATA(" + collectionName + ", 1))[" + indexName + "]"
			End If
			result.Append(indent + "{~n")
			If persistentEach Then
				result.Append(indent + "    " + collectionName + " = " + DebugManagedValue(EmitExpression(eachStatement.collection), IR_MANAGED_REFERENCE_ARRAY, eachStatement.collection.semanticType, eachStatement.source) + ";~n")
				result.Append(indent + "    " + indexName + " = 0;~n")
			Else
				Local collectionType:String = "BBARRAY"
				Local indexType:String = "BBUINT"
				If EmbeddedArrayTypes() Then
					collectionType = "BMXEmbeddedArray *"
					indexType = "uint32_t"
				End If
				If rootedCollection.length Then result.Append(indent + "    " + collectionName + " = " + DebugManagedValue(EmitExpression(eachStatement.collection), IR_MANAGED_REFERENCE_ARRAY, eachStatement.collection.semanticType, eachStatement.source) + ";~n") Else result.Append(indent + "    " + collectionType + " " + collectionName + " = " + DebugManagedValue(EmitExpression(eachStatement.collection), IR_MANAGED_REFERENCE_ARRAY, eachStatement.collection.semanticType, eachStatement.source) + ";~n")
				result.Append(indent + "    " + indexType + " " + indexName + " = 0;~n")
			End If
			If EmbeddedArrayTypes() Then
				result.Append(indent + "    for (; " + indexName + " < (uint32_t)" + collectionName + "->length; " + indexName + " = " + indexName + " + 1) {~n")
			Else
				result.Append(indent + "    for (; " + indexName + " < (BBUINT)" + collectionName + "->scales[0]; " + indexName + " = " + indexName + " + 1) {~n")
			End If
			If safeArrayPoll Then result.Append(EmitEmbeddedGCPoll(indent + "        "))
			If persistentEach Or rootedElement.length Then result.Append(indent + "        " + elementName + " = " + element + ";~n") Else result.Append(indent + "        " + CType(eachStatement.elementType, eachStatement.source) + " " + elementName + " = " + element + ";~n")
			If eachStatement.filtersStringObjects
				If EmbeddedObjectTypes()
					result.Append(indent + "        if (bmx_embedded_object_is_string((BMXEmbeddedObject *)" + elementName + ") == 0) { continue; }~n")
				Else
					result.Append(indent + "        if (bbObjectIsString((BBOBJECT)" + elementName + ") == 0) { continue; }~n")
				End If
			End If
			Local target:String
			If eachStatement.declaresVariable Then
				Local name:String = LocalName(eachStatement.variableSymbolId, eachStatement.variableName)
				If persistentEach Then name = String(localNames.ValueForKey(eachStatement.variableSymbolId))
				localNames.Insert(eachStatement.variableSymbolId, name)
				target = name
				If persistentEach Or rootedVariable Then result.Append(indent + "        " + name + " = " + EmitExpression(eachStatement.elementValue) + ";~n") Else result.Append(indent + "        " + CType(eachStatement.variableType, eachStatement.source) + " " + name + " = " + EmitExpression(eachStatement.elementValue) + ";~n")
			Else
				target = EmitExpression(eachStatement.target)
				result.Append(indent + "        " + target + " = " + EmitExpression(eachStatement.elementValue) + ";~n")
			End If
			If eachStatement.filtersNullObjects
				If EmbeddedObjectTypes()
					result.Append(indent + "        if ((void *)" + target + " == (void *)&bmx_embedded_null_object) { continue; }~n")
				Else
					result.Append(indent + "        if ((BBOBJECT)" + target + " == (BBOBJECT)&bbNullObject) { continue; }~n")
				End If
			End If
			If Not safeArrayPoll Then embeddedUnrootedScopeDepth :+ 1
			result.Append(EmitBlockContents(eachStatement.body, indent + "        "))
			If Not safeArrayPoll Then embeddedUnrootedScopeDepth :- 1
			If eachStatement.hasContinue Then result.Append(indent + "        " + LoopContinueLabel(eachStatement.loopId) + ": ;~n")
			result.Append(indent + "    }~n")
			If eachStatement.hasExit Then result.Append(indent + "    " + LoopExitLabel(eachStatement.loopId) + ": ;~n")
			If rootedElement.length Then result.Append(indent + "    " + elementName + " = " + CDefaultValue(eachStatement.elementType) + ";~n")
			If rootedVariable And eachStatement.declaresVariable Then result.Append(indent + "    " + LocalName(eachStatement.variableSymbolId, eachStatement.variableName) + " = " + CDefaultValue(eachStatement.variableType) + ";~n")
			If rootedCollection.length Then result.Append(indent + "    " + collectionName + " = " + CDefaultValue(eachStatement.collection.semanticType) + ";~n")
			Return CompleteStatementOutput(result, indent + "}~n")
		End If
		Local stringEachStatement:TCompilerIrForEachString = TCompilerIrForEachString(statement)
		If stringEachStatement Then
			RegisterLoopDebugDepth(stringEachStatement.loopId)
			Local collectionName:String = TemporaryName(stringEachStatement.collectionTemporaryId)
			Local indexName:String = TemporaryName(stringEachStatement.indexTemporaryId)
			Local elementName:String = TemporaryName(stringEachStatement.elementTemporaryId)
			Local persistentEach:Int = currentRoutine And currentRoutine.isIteratorMoveNext And localNames.Contains(stringEachStatement.collectionTemporaryId)
			Local rootedCollection:String
			If Not persistentEach Then rootedCollection = RegisterEmbeddedScopeTemporary(stringEachStatement.collectionTemporaryId, "String", stringEachStatement.source)
			If rootedCollection.length Then collectionName = rootedCollection
			Local safeStringPoll:Int = rootedCollection.length And Not EmbeddedGcRootStorageType(stringEachStatement.variableType)
			Local collectionType:String = CType("String", stringEachStatement.source)
			Local indexType:String = CType("UInt", stringEachStatement.source)
			Local elementType:String = CType("Int", stringEachStatement.source)
			If persistentEach Then
				collectionName = String(localNames.ValueForKey(stringEachStatement.collectionTemporaryId))
				indexName = String(localNames.ValueForKey(stringEachStatement.indexTemporaryId))
				elementName = String(localNames.ValueForKey(stringEachStatement.elementTemporaryId))
			Else
				localNames.Insert(stringEachStatement.collectionTemporaryId, collectionName)
				localNames.Insert(stringEachStatement.indexTemporaryId, indexName)
				localNames.Insert(stringEachStatement.elementTemporaryId, elementName)
			End If
			result.Append(indent + "{~n")
			If persistentEach Then
				result.Append(indent + "    " + collectionName + " = " + DebugManagedValue(EmitExpression(stringEachStatement.collection), IR_MANAGED_REFERENCE_STRING, stringEachStatement.collection.semanticType, stringEachStatement.source) + ";~n")
				result.Append(indent + "    " + indexName + " = 0;~n")
			Else
				If rootedCollection.length Then result.Append(indent + "    " + collectionName + " = " + DebugManagedValue(EmitExpression(stringEachStatement.collection), IR_MANAGED_REFERENCE_STRING, stringEachStatement.collection.semanticType, stringEachStatement.source) + ";~n") Else result.Append(indent + "    " + collectionType + " " + collectionName + " = " + DebugManagedValue(EmitExpression(stringEachStatement.collection), IR_MANAGED_REFERENCE_STRING, stringEachStatement.collection.semanticType, stringEachStatement.source) + ";~n")
				result.Append(indent + "    " + indexType + " " + indexName + " = 0;~n")
			End If
			result.Append(indent + "    for (; " + indexName + " < (" + indexType + ")" + collectionName + "->length; " + indexName + " = " + indexName + " + 1) {~n")
			If safeStringPoll Then result.Append(EmitEmbeddedGCPoll(indent + "        "))
			If persistentEach Then result.Append(indent + "        " + elementName + " = (" + elementType + ")" + collectionName + "->buf[" + indexName + "];~n") Else result.Append(indent + "        " + elementType + " " + elementName + " = (" + elementType + ")" + collectionName + "->buf[" + indexName + "];~n")
			Local convertedElement:String = "((" + CType(stringEachStatement.variableType, stringEachStatement.source) + ")(" + elementName + "))"
			If stringEachStatement.declaresVariable Then
				Local name:String = LocalName(stringEachStatement.variableSymbolId, stringEachStatement.variableName)
				If persistentEach Then name = String(localNames.ValueForKey(stringEachStatement.variableSymbolId))
				localNames.Insert(stringEachStatement.variableSymbolId, name)
				If persistentEach Then result.Append(indent + "        " + name + " = " + convertedElement + ";~n") Else result.Append(indent + "        " + CType(stringEachStatement.variableType, stringEachStatement.source) + " " + name + " = " + convertedElement + ";~n")
			Else
				result.Append(indent + "        " + EmitExpression(stringEachStatement.target) + " = " + convertedElement + ";~n")
			End If
			If Not safeStringPoll Then embeddedUnrootedScopeDepth :+ 1
			result.Append(EmitBlockContents(stringEachStatement.body, indent + "        "))
			If Not safeStringPoll Then embeddedUnrootedScopeDepth :- 1
			If stringEachStatement.hasContinue Then result.Append(indent + "        " + LoopContinueLabel(stringEachStatement.loopId) + ": ;~n")
			result.Append(indent + "    }~n")
			If stringEachStatement.hasExit Then result.Append(indent + "    " + LoopExitLabel(stringEachStatement.loopId) + ": ;~n")
			If rootedCollection.length Then result.Append(indent + "    " + collectionName + " = " + CDefaultValue("String") + ";~n")
			Return CompleteStatementOutput(result, indent + "}~n")
		End If
		Local staticEachStatement:TCompilerIrForEachStaticArray = TCompilerIrForEachStaticArray(statement)
		If staticEachStatement Then
			RegisterLoopDebugDepth(staticEachStatement.loopId)
			Local collectionName:String = TemporaryName(staticEachStatement.collectionTemporaryId)
			Local indexName:String = TemporaryName(staticEachStatement.indexTemporaryId)
			Local elementName:String = TemporaryName(staticEachStatement.elementTemporaryId)
			Local elementCType:String = CType(staticEachStatement.elementType, staticEachStatement.source)
			Local persistentEach:Int = currentRoutine And currentRoutine.isIteratorMoveNext And localNames.Contains(staticEachStatement.collectionTemporaryId)
			Local fieldAccess:TCompilerIrFieldAccess = TCompilerIrFieldAccess(staticEachStatement.collection)
			Local fieldOwner:String
			Local fieldMember:String
			If Not persistentEach And fieldAccess And Not fieldAccess.structId.length And Not fieldAccess.importedStructId.length And EmbeddedObjectStorageType(fieldAccess.receiver.semanticType) Then
				If fieldAccess.importedFieldId.length Then
					Local importedField:TCompilerIrImportedField = TCompilerIrImportedField(importedFieldsById.ValueForKey(fieldAccess.importedFieldId))
					If importedField Then fieldMember = importedField.abiName
				Else If fieldAccess.fieldId.length Then
					fieldMember = FieldName(fieldAccess.classId, fieldAccess.fieldId)
				End If
				If fieldMember.length Then fieldOwner = RegisterEmbeddedScopeTemporary(staticEachStatement.collectionTemporaryId + ".owner", fieldAccess.receiver.semanticType, staticEachStatement.source)
			End If
			' A rooted value Struct keeps its field address stable and traces its elements.
			Local rootedStructField:Int = fieldAccess And (fieldAccess.structId.length Or fieldAccess.importedStructId.length) And Not fieldAccess.receiverIsPointer And EmbeddedManagedStructType(fieldAccess.receiver.semanticType) And EmbeddedRootedSymbolStorage(fieldAccess.receiver)
			Local stableStorage:Int = Not persistentEach And (EmbeddedStableStaticArrayStorage(staticEachStatement.collection) Or fieldOwner.length Or rootedStructField)
			Local rootedElement:String
			If stableStorage Then rootedElement = RegisterEmbeddedScopeTemporary(staticEachStatement.elementTemporaryId, staticEachStatement.elementType, staticEachStatement.source)
			If rootedElement.length Then elementName = rootedElement
			Local rootedVariable:Int
			If stableStorage And staticEachStatement.declaresVariable And EmbeddedGcRootStorageType(staticEachStatement.variableType) Then
				rootedVariable = RegisterEmbeddedLoopVariable(staticEachStatement.variableSymbolId, staticEachStatement.variableName, staticEachStatement.variableType, staticEachStatement.source)
			End If
			If stableStorage And Not staticEachStatement.declaresVariable Then rootedVariable = EmbeddedRootedExistingTarget(staticEachStatement.target)
			Local safeStaticPoll:Int = stableStorage And (Not EmbeddedGcRootStorageType(staticEachStatement.elementType) Or rootedElement.length) And (Not EmbeddedGcRootStorageType(staticEachStatement.variableType) Or rootedVariable)
			If persistentEach Then
				collectionName = String(localNames.ValueForKey(staticEachStatement.collectionTemporaryId))
				indexName = String(localNames.ValueForKey(staticEachStatement.indexTemporaryId))
				elementName = String(localNames.ValueForKey(staticEachStatement.elementTemporaryId))
			Else
				localNames.Insert(staticEachStatement.collectionTemporaryId, collectionName)
				localNames.Insert(staticEachStatement.indexTemporaryId, indexName)
				localNames.Insert(staticEachStatement.elementTemporaryId, elementName)
			End If
			result.Append(indent + "{~n")
			If persistentEach Then
				result.Append(indent + "    " + collectionName + " = " + EmitExpression(staticEachStatement.collection) + ";~n")
				result.Append(indent + "    " + indexName + " = 0;~n")
			Else
				If fieldOwner.length Then
					result.Append(indent + "    " + fieldOwner + " = " + EmitExpression(fieldAccess.receiver) + ";~n")
					result.Append(indent + "    " + elementCType + " *" + collectionName + " = (" + DebugObjectReceiver(fieldOwner, fieldAccess.receiver.semanticType, fieldAccess.source) + "->" + fieldMember + ");~n")
				Else
					result.Append(indent + "    " + elementCType + " *" + collectionName + " = " + EmitExpression(staticEachStatement.collection) + ";~n")
				End If
				result.Append(indent + "    " + StaticArrayIndexCType() + " " + indexName + " = 0;~n")
			End If
			result.Append(indent + "    for (; " + indexName + " < (" + StaticArrayIndexCType() + ")" + staticEachStatement.length + "; " + indexName + " = " + indexName + " + 1) {~n")
			If safeStaticPoll Then result.Append(EmitEmbeddedGCPoll(indent + "        "))
			If persistentEach Or rootedElement.length Then result.Append(indent + "        " + elementName + " = " + collectionName + "[" + indexName + "];~n") Else result.Append(indent + "        " + elementCType + " " + elementName + " = " + collectionName + "[" + indexName + "];~n")
			Local convertedElement:String = elementName
			If Not staticEachStatement.elementStructId.length And Not staticEachStatement.elementImportedStructId.length Then convertedElement = "((" + CType(staticEachStatement.variableType, staticEachStatement.source) + ")(" + elementName + "))"
			If staticEachStatement.declaresVariable Then
				Local name:String = LocalName(staticEachStatement.variableSymbolId, staticEachStatement.variableName)
				If persistentEach Then name = String(localNames.ValueForKey(staticEachStatement.variableSymbolId))
				localNames.Insert(staticEachStatement.variableSymbolId, name)
				If persistentEach Or rootedVariable Then result.Append(indent + "        " + name + " = " + convertedElement + ";~n") Else result.Append(indent + "        " + CType(staticEachStatement.variableType, staticEachStatement.source) + " " + name + " = " + convertedElement + ";~n")
			Else
				result.Append(indent + "        " + EmitExpression(staticEachStatement.target) + " = " + convertedElement + ";~n")
			End If
			If Not safeStaticPoll Then embeddedUnrootedScopeDepth :+ 1
			result.Append(EmitBlockContents(staticEachStatement.body, indent + "        "))
			If Not safeStaticPoll Then embeddedUnrootedScopeDepth :- 1
			If staticEachStatement.hasContinue Then result.Append(indent + "        " + LoopContinueLabel(staticEachStatement.loopId) + ": ;~n")
			result.Append(indent + "    }~n")
			If staticEachStatement.hasExit Then result.Append(indent + "    " + LoopExitLabel(staticEachStatement.loopId) + ": ;~n")
			If rootedElement.length Then result.Append(indent + "    " + elementName + " = " + CDefaultValue(staticEachStatement.elementType) + ";~n")
			If rootedVariable And staticEachStatement.declaresVariable Then result.Append(indent + "    " + LocalName(staticEachStatement.variableSymbolId, staticEachStatement.variableName) + " = " + CDefaultValue(staticEachStatement.variableType) + ";~n")
			If fieldOwner.length Then result.Append(indent + "    " + fieldOwner + " = " + CDefaultValue(fieldAccess.receiver.semanticType) + ";~n")
			Return CompleteStatementOutput(result, indent + "}~n")
		End If
		Local objectEachStatement:TCompilerIrForEachObject = TCompilerIrForEachObject(statement)
		If objectEachStatement Then
			RegisterLoopDebugDepth(objectEachStatement.loopId)
			Local collectionName:String = String(localNames.ValueForKey(objectEachStatement.collectionTemporaryId))
			Local iteratorName:String = String(localNames.ValueForKey(objectEachStatement.iteratorTemporaryId))
			Local elementName:String = String(localNames.ValueForKey(objectEachStatement.elementTemporaryId))
			Local persistentEach:Int = currentRoutine And currentRoutine.isIteratorMoveNext And collectionName.length And iteratorName.length And elementName.length
			If Not collectionName.length Then collectionName = TemporaryName(objectEachStatement.collectionTemporaryId)
			If Not iteratorName.length Then iteratorName = TemporaryName(objectEachStatement.iteratorTemporaryId)
			If Not elementName.length Then elementName = TemporaryName(objectEachStatement.elementTemporaryId)
			Local rootedCollection:String
			Local rootedIterator:String
			Local rootedElement:String
			If Not persistentEach Then
				rootedCollection = RegisterEmbeddedScopeTemporary(objectEachStatement.collectionTemporaryId, objectEachStatement.collectionType, objectEachStatement.source)
				rootedIterator = RegisterEmbeddedScopeTemporary(objectEachStatement.iteratorTemporaryId, objectEachStatement.iteratorType, objectEachStatement.source)
				rootedElement = RegisterEmbeddedScopeTemporary(objectEachStatement.elementTemporaryId, objectEachStatement.elementType, objectEachStatement.source, True)
			End If
			If rootedCollection.length Then collectionName = rootedCollection
			If rootedIterator.length Then iteratorName = rootedIterator
			If rootedElement.length Then elementName = rootedElement
			Local rootedVariable:Int
			If rootedCollection.length And objectEachStatement.declaresVariable And EmbeddedGcRootStorageType(objectEachStatement.variableType) Then
				rootedVariable = RegisterEmbeddedLoopVariable(objectEachStatement.variableSymbolId, objectEachStatement.variableName, objectEachStatement.variableType, objectEachStatement.source, True)
			End If
			localNames.Insert(objectEachStatement.collectionTemporaryId, collectionName)
			localNames.Insert(objectEachStatement.iteratorTemporaryId, iteratorName)
			localNames.Insert(objectEachStatement.elementTemporaryId, elementName)
			result.Append(indent + "{~n")
			If persistentEach Then
				result.Append(indent + "    " + collectionName + " = " + EmitExpression(objectEachStatement.collection) + ";~n")
				result.Append(indent + "    " + iteratorName + " = " + EmitExpression(objectEachStatement.iteratorInitializer) + ";~n")
			Else
				If rootedCollection.length Then result.Append(indent + "    " + collectionName + " = " + EmitExpression(objectEachStatement.collection) + ";~n") Else result.Append(indent + "    " + CType(objectEachStatement.collectionType, objectEachStatement.source) + " " + collectionName + " = " + EmitExpression(objectEachStatement.collection) + ";~n")
				If rootedIterator.length Then result.Append(indent + "    " + iteratorName + " = " + EmitExpression(objectEachStatement.iteratorInitializer) + ";~n") Else result.Append(indent + "    " + CType(objectEachStatement.iteratorType, objectEachStatement.source) + " " + iteratorName + " = " + EmitExpression(objectEachStatement.iteratorInitializer) + ";~n")
			End If
			Local cleanup:TCompilerIrUsingResource = objectEachStatement.iteratorCleanup
			Local cleanupRooted:Int
			Local exceptionName:String
			Local failedName:String
			If cleanup Then
				If persistentEach Then
					result.Append(indent + "    " + SymbolName(cleanup.variable.symbolId, cleanup.variable.name) + " = " + CDefaultValue(cleanup.variable.semanticType) + ";~n")
				Else
					result.Append(EmitStatementBody(cleanup.variable, indent + "    "))
					cleanupRooted = RegisterEmbeddedRootLocal(cleanup.variable)
				End If
				RegisterCleanupDebugDepth([cleanup])
				Local cleanupName:String = LocalName(cleanup.variable.symbolId, cleanup.variable.name)
				If persistentEach Then cleanupName = SymbolName(cleanup.variable.symbolId, cleanup.variable.name)
				result.Append(indent + "    " + cleanupName + " = " + EmitExpression(cleanup.initializer) + ";~n")
				If Not persistentEach Then
					exceptionName = "bmx_each_" + SafeIdentifier(objectEachStatement.loopId) + "_exception"
					failedName = "bmx_each_" + SafeIdentifier(objectEachStatement.loopId) + "_failed"
					If EmbeddedObjectTypes() Then
						exceptionName = RegisterEmbeddedExceptionRoot("pico.each.exception." + objectEachStatement.loopId, exceptionName, "__pico_exception", objectEachStatement.source)
						Local picoFrameName:String = "bmx_embedded_each_" + SafeIdentifier(objectEachStatement.loopId) + "_frame"
						result.Append(indent + "    BMXEmbeddedExceptionFrame " + picoFrameName + ";~n")
						result.Append(indent + "    volatile int32_t " + failedName + " = 0;~n")
						result.Append(indent + "    bmx_embedded_exception_enter(&" + picoFrameName + ");~n")
						result.Append(indent + "    switch (setjmp(" + picoFrameName + ".buffer)) {~n")
						result.Append(indent + "    case 0: {~n")
					Else
						result.Append(indent + "    BBOBJECT " + exceptionName + " = (BBOBJECT)&bbNullObject;~n")
						result.Append(indent + "    BBINT " + failedName + " = 0;~n")
						result.Append(indent + "    bbExTry {~n")
						result.Append(indent + "    case 0: {~n")
						If DebugEnabled() Then result.Append(indent + "        bbOnDebugPushExState();~n")
					End If
				End If
			End If
			Local safeObjectPoll:Int = rootedCollection.length And rootedIterator.length And (Not EmbeddedGcRootStorageType(objectEachStatement.elementType) Or rootedElement.length) And (Not EmbeddedGcRootStorageType(objectEachStatement.variableType) Or rootedVariable) And (Not cleanup Or cleanupRooted)
			Local loopIndent:String = indent + "    "
			If cleanup And Not persistentEach Then loopIndent :+ "    "
			result.Append(loopIndent + "while (" + EmitExpression(objectEachStatement.advance) + ") {~n")
			If safeObjectPoll Then result.Append(EmitEmbeddedGCPoll(loopIndent + "    "))
			If persistentEach Or rootedElement.length Then result.Append(loopIndent + "    " + elementName + " = " + EmitExpression(objectEachStatement.current) + ";~n") Else result.Append(loopIndent + "    " + CType(objectEachStatement.elementType, objectEachStatement.source) + " " + elementName + " = " + EmitExpression(objectEachStatement.current) + ";~n")
			If objectEachStatement.filtersStringObjects
				If EmbeddedObjectTypes()
					result.Append(loopIndent + "    if (bmx_embedded_object_is_string((BMXEmbeddedObject *)" + elementName + ") == 0) { continue; }~n")
				Else
					result.Append(loopIndent + "    if (bbObjectIsString((BBOBJECT)" + elementName + ") == 0) { continue; }~n")
				End If
			End If
			Local convertedElement:String = EmitExpression(objectEachStatement.elementValue)
			Local target:String
			If objectEachStatement.declaresVariable Then
				Local name:String = LocalName(objectEachStatement.variableSymbolId, objectEachStatement.variableName)
				If persistentEach Then name = SymbolName(objectEachStatement.variableSymbolId, objectEachStatement.variableName)
				localNames.Insert(objectEachStatement.variableSymbolId, name)
				target = name
				If persistentEach Or rootedVariable Then result.Append(loopIndent + "    " + name + " = " + convertedElement + ";~n") Else result.Append(loopIndent + "    " + CType(objectEachStatement.variableType, objectEachStatement.source) + " " + name + " = " + convertedElement + ";~n")
			Else
				target = EmitExpression(objectEachStatement.target)
				result.Append(loopIndent + "    " + target + " = " + convertedElement + ";~n")
			End If
			If objectEachStatement.filtersNullObjects
				If EmbeddedObjectTypes()
					result.Append(loopIndent + "    if ((void *)" + target + " == (void *)&bmx_embedded_null_object) { continue; }~n")
				Else
					result.Append(loopIndent + "    if ((BBOBJECT)" + target + " == (BBOBJECT)&bbNullObject) { continue; }~n")
				End If
			End If
			If Not safeObjectPoll Then embeddedUnrootedScopeDepth :+ 1
			result.Append(EmitBlockContents(objectEachStatement.body, loopIndent + "    "))
			If Not safeObjectPoll Then embeddedUnrootedScopeDepth :- 1
			If objectEachStatement.hasContinue Then result.Append(loopIndent + "    " + LoopContinueLabel(objectEachStatement.loopId) + ": ;~n")
			result.Append(loopIndent + "}~n")
			If cleanup And Not persistentEach Then
				If EmbeddedObjectTypes() Then result.Append(indent + "        bmx_embedded_exception_leave();~n") Else result.Append(indent + "        bbExLeave();~n")
				If DebugEnabled() And Not EmbeddedObjectTypes() Then result.Append(indent + "        bbOnDebugPopExState();~n")
				result.Append(indent + "    } break;~n")
				result.Append(indent + "    case 1: {~n")
				If DebugEnabled() And Not EmbeddedObjectTypes() Then result.Append(indent + "        bbOnDebugPopExState();~n")
				If EmbeddedObjectTypes() Then result.Append(indent + "        " + exceptionName + " = bmx_embedded_exception_catch();~n") Else result.Append(indent + "        " + exceptionName + " = bbExCatch();~n")
				result.Append(indent + "        " + failedName + " = 1;~n")
				result.Append(indent + "    } break;~n")
				result.Append(indent + "    }~n")
				result.Append(EmitUsingCleanup([cleanup], indent + "    "))
				If EmbeddedObjectTypes() Then result.Append(indent + "    if (" + failedName + ") bmx_embedded_exception_throw(" + exceptionName + ");~n") Else result.Append(indent + "    if (" + failedName + ") bbExThrow((BBObject *)" + exceptionName + ");~n")
			Else If cleanup Then
				result.Append(EmitUsingCleanup([cleanup], indent + "    ", True))
			End If
			If objectEachStatement.hasExit Then result.Append(indent + "    " + LoopExitLabel(objectEachStatement.loopId) + ": ;~n")
			If rootedElement.length Then result.Append(indent + "    " + elementName + " = " + CDefaultValue(objectEachStatement.elementType) + ";~n")
			If rootedVariable Then result.Append(indent + "    " + LocalName(objectEachStatement.variableSymbolId, objectEachStatement.variableName) + " = " + CDefaultValue(objectEachStatement.variableType) + ";~n")
			If rootedIterator.length Then result.Append(indent + "    " + iteratorName + " = " + CDefaultValue(objectEachStatement.iteratorType) + ";~n")
			If rootedCollection.length Then result.Append(indent + "    " + collectionName + " = " + CDefaultValue(objectEachStatement.collectionType) + ";~n")
			Return CompleteStatementOutput(result, indent + "}~n")
		End If
		Local loopControl:TCompilerIrLoopControl = TCompilerIrLoopControl(statement)
		If loopControl Then
			Local cleanup:String = EmitCleanupSteps(loopControl.cleanupSteps, indent)
			Local restoredDebugDepth:Int = CleanupRestoredDebugDepth(loopControl.cleanupSteps)
			If loopControl.controlKind = IR_LOOP_CONTROL_CONTINUE Then
				Return CompleteStatementOutput(result, cleanup + EmitLoopDebugLeaves(loopContinueDebugDepths, loopControl.targetLoopId, indent, restoredDebugDepth) + indent + "goto " + LoopContinueLabel(loopControl.targetLoopId) + ";~n")
			End If
			Return CompleteStatementOutput(result, cleanup + EmitLoopDebugLeaves(loopExitDebugDepths, loopControl.targetLoopId, indent, restoredDebugDepth) + indent + "goto " + LoopExitLabel(loopControl.targetLoopId) + ";~n")
		End If
		AddDiagnostic("BMXC2002", TBccMessages.CBackendIrStatementUnsupported(), statement.source)
		Return CompleteStatementOutput(result, "")
	End Method

	Method EmitCleanupReturn:String(returned:TCompilerIrReturn, indent:String)
		Local result:String
		Local returnName:String
		If returned.expression Then
			Local capturedReturn:TCompilerCCapturedExpression = CaptureExpression(returned.expression)
			result :+ EmitNativeStringPrelude(capturedReturn.nativeStrings, indent)
			returnName = "bmx_cleanup_return_" + nextCleanupReturnId
			nextCleanupReturnId :+ 1
			result :+ indent + ReturnDeclaration(returnName, returned.source) + " = " + capturedReturn.expression + ";~n"
			result :+ EmitNativeStringCleanup(capturedReturn.nativeStrings, indent)
		End If
		Local restoredDebugDepth:Int = CleanupRestoredDebugDepth(returned.cleanupSteps)
		result :+ EmitCleanupSteps(returned.cleanupSteps, indent)
		result :+ EmitDebugLeaves(restoredDebugDepth, indent)
		result :+ EmitEmbeddedRootFrameLeave(indent)
		If currentIsMain And Not returned.expression Then Return result + indent + "return 0;~n"
		If returned.expression Then Return result + indent + "return " + returnName + ";~n"
		If currentReturnType.ToLower() <> "void" Then Return result + indent + "return " + CurrentReturnDefault(returned.source) + ";~n"
		Return result + indent + "return;~n"
	End Method

	Method EmitCleanupSteps:String(cleanupSteps:TCompilerIrCleanupStep[], indent:String)
		Local result:String
		For Local cleanupStep:TCompilerIrCleanupStep = EachIn cleanupSteps
			Local retainedIteratorCleanup:Int = IsRetainedIteratorCleanup(cleanupStep)
			If Not retainedIteratorCleanup Then
				result :+ ExceptionLeaveStatement(indent)
				If DebugEnabled() Then result :+ indent + "bbOnDebugPopExState();~n"
			End If
			If cleanupStep And cleanupStep.usingResources.length Then result :+ EmitUsingCleanup(cleanupStep.usingResources, indent, retainedIteratorCleanup)
			If cleanupStep And cleanupStep.finallyBody Then result :+ EmitBlockContents(cleanupStep.finallyBody, indent)
		Next
		Return result
	End Method

	Method IsRetainedIteratorCleanup:Int(cleanupStep:TCompilerIrCleanupStep)
		If Not cleanupStep Or Not currentRoutine Or Not currentRoutine.isIteratorMoveNext Or Not currentIteratorFactory Then Return False
		If Not cleanupStep.usingResources.length Then Return False
		For Local cleanupResource:TCompilerIrUsingResource = EachIn cleanupStep.usingResources
			If Not cleanupResource Or Not cleanupResource.variable Then Return False
			Local retained:Int
			For Local resource:TCompilerIrUsingResource = EachIn currentIteratorFactory.iteratorOwnedResources
				If resource And resource.variable And resource.variable.symbolId = cleanupResource.variable.symbolId Then retained = True; Exit
			Next
			If Not retained Then Return False
		Next
		Return True
	End Method

	Method ReturnDeclaration:String(name:String, source:TCompilerSourceLocation)
		If currentCallableReturnType.length Then
			Return CCallableFieldDeclaration(currentCallableReturnType, currentCallableReturnParameters, name, source, currentCallableReturnCallingConvention)
		End If
		Return CType(currentReturnType, source) + " " + name
	End Method

	Method EmitConditionalChain:String(conditional:TCompilerIrIf, clauseIndex:Int, indent:String)
		Local condition:TCompilerIrExpression
		Local body:TCompilerIrBlock
		If clauseIndex < 0 Then
			condition = conditional.condition
			body = conditional.thenBody
		Else
			condition = conditional.elseIfClauses[clauseIndex].condition
			body = conditional.elseIfClauses[clauseIndex].body
		End If

		Local firstConditionTemporary:Int = temporaryOrder.length
		Local captured:TCompilerCCapturedExpression = CaptureExpression(condition, True)
		Local result:String
		Local conditionText:String = captured.expression
		Local conditionCleanup:String = EmitEmbeddedManagedTemporaryCleanup(firstConditionTemporary, indent + "    ")
		Local wrapped:Int = captured.nativeStrings.names.length > 0 Or conditionCleanup.length > 0
		If wrapped Then
			Local conditionName:String = "bmx_native_condition_" + nextNativeStringId
			nextNativeStringId :+ 1
			result :+ indent + "{~n"
			result :+ EmitNativeStringPrelude(captured.nativeStrings, indent + "    ")
			Local conditionType:String = "BBINT"
			If EmbeddedObjectTypes() Then conditionType = "int32_t"
			result :+ indent + "    " + conditionType + " " + conditionName + " = (" + conditionType + ")(" + conditionText + ");~n"
			result :+ EmitNativeStringCleanup(captured.nativeStrings, indent + "    ")
			result :+ conditionCleanup
			conditionText = conditionName
			indent :+ "    "
		End If

		result :+ indent + "if (" + conditionText + ") {~n"
		result :+ EmitBlockContents(body, indent + "    ")
		result :+ indent + "}"
		Local nextClause:Int = clauseIndex + 1
		If nextClause < conditional.elseIfClauses.length Then
			result :+ " else {~n"
			result :+ EmitConditionalChain(conditional, nextClause, indent + "    ")
			result :+ indent + "}"
		Else If conditional.elseBody Then
			result :+ " else {~n"
			result :+ EmitBlockContents(conditional.elseBody, indent + "    ")
			result :+ indent + "}"
		End If
		result :+ "~n"
		If wrapped Then
			indent = indent[..indent.length - 4]
			result :+ indent + "}~n"
		End If
		Return result
	End Method

	Method EmitEmbeddedSelectCases:String(selected:TCompilerIrSelect, selectorName:String, caseIndex:Int, indent:String)
		If caseIndex >= selected.cases.length Then
			If selected.defaultBody Then Return EmitBlockContents(selected.defaultBody, indent)
			Return ""
		End If
		Local selectedCase:TCompilerIrSelectCase = selected.cases[caseIndex]
		Local matchName:String = "bmx_embedded_select_match_" + nextNativeStringId
		nextNativeStringId :+ 1
		Local result:String = indent + "{~n"
		result :+ indent + "    int32_t " + matchName + " = 0;~n"
		For Local valueIndex:Int = 0 Until selectedCase.values.length
			Local firstValueTemporary:Int = temporaryOrder.length
			Local capturedValue:TCompilerCCapturedExpression = CaptureExpression(selectedCase.values[valueIndex])
			Local comparison:String
			If selected.stringComparison Then
				comparison = "bmx_embedded_string_equals(" + selectorName + ", " + capturedValue.expression + ") != 0"
			Else If selected.managedIdentityComparison Then
				comparison = "(void *)" + selectorName + " == (void *)" + capturedValue.expression
			Else
				comparison = selectorName + " == " + capturedValue.expression
			End If
			result :+ indent + "    if (!" + matchName + ") {~n"
			result :+ EmitNativeStringPrelude(capturedValue.nativeStrings, indent + "        ")
			result :+ indent + "        " + matchName + " = (int32_t)(" + comparison + ");~n"
			result :+ EmitNativeStringCleanup(capturedValue.nativeStrings, indent + "        ")
			result :+ EmitEmbeddedManagedTemporaryCleanup(firstValueTemporary, indent + "        ")
			result :+ indent + "    }~n"
		Next
		result :+ indent + "    if (" + matchName + ") {~n"
		result :+ EmitBlockContents(selectedCase.body, indent + "        ")
		If caseIndex + 1 < selected.cases.length Or selected.defaultBody Then
			result :+ indent + "    } else {~n"
			result :+ EmitEmbeddedSelectCases(selected, selectorName, caseIndex + 1, indent + "        ")
			result :+ indent + "    }~n"
		Else
			result :+ indent + "    }~n"
		End If
		Return result + indent + "}~n"
	End Method

	Method EmitUsingCleanup:String(resources:TCompilerIrUsingResource[], indent:String, clearResources:Int = False)
		If EmbeddedObjectTypes() Then Return EmitEmbeddedUsingCleanup(resources, indent, clearResources)
		Local result:String
		For Local resourceIndex:Int = resources.length - 1 To 0 Step -1
			Local resource:TCompilerIrUsingResource = resources[resourceIndex]
			result :+ indent + "if (" + EmitCondition(resource.truth) + ") {~n"
			result :+ indent + "    bbExTry {~n"
			result :+ indent + "    case 0: {~n"
			If DebugEnabled() Then result :+ indent + "        bbOnDebugPushExState();~n"
			result :+ indent + "        " + EmitExpression(resource.closeCall) + ";~n"
			result :+ indent + "        bbExLeave();~n"
			If DebugEnabled() Then result :+ indent + "        bbOnDebugPopExState();~n"
			result :+ indent + "    } break;~n"
			result :+ indent + "    case 1: {"
			If DebugEnabled() Then result :+ " bbOnDebugPopExState();"
			result :+ " (void)bbExCatch(); } break;~n"
			result :+ indent + "    }~n"
			result :+ indent + "}~n"
			If clearResources And resource.variable Then result :+ indent + SymbolName(resource.variable.symbolId, resource.variable.name) + " = " + CDefaultValue(resource.variable.semanticType) + ";~n"
		Next
		Return result
	End Method

	Method EmitEmbeddedUsing:String(usingStatement:TCompilerIrUsing, indent:String)
		If currentRoutine And currentRoutine.isIteratorMoveNext And usingStatement.retainedInIterator Then
			AddDiagnostic("BMXC2103", TBccMessages.CBackendPicoUsingAcrossYieldUnsupported(), usingStatement.source)
			Return ""
		End If
		Local usingId:String = SafeIdentifier(usingStatement.usingId)
		Local frameName:String = "bmx_embedded_" + usingId + "_frame"
		Local failedName:String = "bmx_embedded_" + usingId + "_failed"
		Local exceptionName:String = RegisterEmbeddedExceptionRoot("pico.using.exception." + usingId, "bmx_embedded_" + usingId + "_exception", "__pico_exception", usingStatement.source)
		Local result:String = indent + "{~n"
		For Local resource:TCompilerIrUsingResource = EachIn usingStatement.resources
			result :+ EmitStatementBody(resource.variable, indent + "    ")
		Next
		RegisterCleanupDebugDepth(usingStatement.resources)
		result :+ indent + "    BMXEmbeddedExceptionFrame " + frameName + ";~n"
		result :+ indent + "    volatile int32_t " + failedName + " = 0;~n"
		result :+ indent + "    bmx_embedded_exception_enter(&" + frameName + ");~n"
		result :+ indent + "    switch (setjmp(" + frameName + ".buffer)) {~n"
		result :+ indent + "    case 0: {~n"
		Local firstBodyTemporary:Int = temporaryOrder.length
		For Local resource:TCompilerIrUsingResource = EachIn usingStatement.resources
			Local resourceName:String = LocalName(resource.variable.symbolId, resource.variable.name)
			result :+ indent + "        " + resourceName + " = " + EmitExpression(resource.initializer) + ";~n"
		Next
		result :+ EmitBlockContents(usingStatement.body, indent + "        ")
		result :+ indent + "        bmx_embedded_exception_leave();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		result :+ indent + "        " + exceptionName + " = bmx_embedded_exception_catch();~n"
		result :+ EmitEmbeddedManagedTemporaryCleanup(firstBodyTemporary, indent + "        ")
		result :+ indent + "        " + failedName + " = 1;~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    }~n"
		result :+ EmitEmbeddedUsingCleanup(usingStatement.resources, indent + "    ")
		result :+ indent + "    if (" + failedName + ") bmx_embedded_exception_throw(" + exceptionName + ");~n"
		Return result + indent + "}~n"
	End Method

	Method EmitEmbeddedUsingCleanup:String(resources:TCompilerIrUsingResource[], indent:String, clearResources:Int = False)
		Local result:String
		For Local resourceIndex:Int = resources.length - 1 To 0 Step -1
			Local resource:TCompilerIrUsingResource = resources[resourceIndex]
			Local cleanupId:Int = nextTryFinallyId
			nextTryFinallyId :+ 1
			Local frameName:String = "bmx_embedded_using_close_" + cleanupId + "_frame"
			result :+ indent + "if (" + EmitCondition(resource.truth) + ") {~n"
			result :+ indent + "    BMXEmbeddedExceptionFrame " + frameName + ";~n"
			result :+ indent + "    bmx_embedded_exception_enter(&" + frameName + ");~n"
			result :+ indent + "    switch (setjmp(" + frameName + ".buffer)) {~n"
			result :+ indent + "    case 0: {~n"
			result :+ indent + "        " + EmitExpression(resource.closeCall) + ";~n"
			result :+ indent + "        bmx_embedded_exception_leave();~n"
			result :+ indent + "    } break;~n"
			result :+ indent + "    case 1: { (void)bmx_embedded_exception_catch(); } break;~n"
			result :+ indent + "    }~n"
			result :+ indent + "}~n"
			If clearResources And resource.variable Then result :+ indent + SymbolName(resource.variable.symbolId, resource.variable.name) + " = " + CDefaultValue(resource.variable.semanticType) + ";~n"
		Next
		Return result
	End Method

	Method DataReadConversionName:String(kind:Int, source:TCompilerSourceLocation)
		Select kind
			Case DATA_READ_CONVERSION_INT Return "bbConvertToInt"
			Case DATA_READ_CONVERSION_UINT Return "bbConvertToUInt"
			Case DATA_READ_CONVERSION_FLOAT Return "bbConvertToFloat"
			Case DATA_READ_CONVERSION_DOUBLE Return "bbConvertToDouble"
			Case DATA_READ_CONVERSION_LONG Return "bbConvertToLong"
			Case DATA_READ_CONVERSION_ULONG Return "bbConvertToULong"
			Case DATA_READ_CONVERSION_SIZET Return "bbConvertToSizet"
			Case DATA_READ_CONVERSION_LONGINT Return "bbConvertToLongInt"
			Case DATA_READ_CONVERSION_ULONGINT Return "bbConvertToULongInt"
			Case DATA_READ_CONVERSION_STRING Return "bbConvertToString"
		End Select
		AddDiagnostic("BMXC2083", TBccMessages.CBackendReadDataConversionUnsupported(), source)
		Return "bbConvertToInt"
	End Method

	Method CurrentReturnDefault:String(source:TCompilerSourceLocation)
		If currentCallableReturnType.length Then Return CallableSentinel(currentCallableReturnType, currentCallableReturnParameters, source, currentCallableReturnCallingConvention)
		Return CDefaultValue(currentReturnType)
	End Method

	Method EmitTryFinally:String(guarded:TCompilerIrTry, indent:String)
		If EmbeddedObjectTypes() Then Return EmitEmbeddedTryFinally(guarded, indent)
		If currentRoutine And currentRoutine.isIteratorMoveNext And guarded.retainedInIterator Then Return EmitIteratorTryFinally(guarded, indent)
		If DebugEnabled() And guarded.finallyBody Then cleanupFinallyDebugDepths.Insert(guarded.finallyBody, String(debugScopeDepth))
		Local tryId:Int = nextTryFinallyId
		nextTryFinallyId :+ 1
		Local exceptionName:String = "bmx_try" + tryId + "_exception"
		Local failedName:String = "bmx_try" + tryId + "_failed"
		Local result:String = indent + "{~n"
		result :+ indent + "    BBOBJECT " + exceptionName + " = (BBOBJECT)&bbNullObject;~n"
		result :+ indent + "    BBINT " + failedName + " = 0;~n"
		result :+ indent + "    bbExTry {~n"
		result :+ indent + "    case 0: {~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPushExState();~n"
		If guarded.catches.length Then
			Local catchOnly:TCompilerIrTry = New TCompilerIrTry
			catchOnly.body = guarded.body
			catchOnly.catches = guarded.catches
			result :+ EmitTryCatch(catchOnly, indent + "        ")
		Else
			result :+ EmitBlockContents(guarded.body, indent + "        ")
		End If
		result :+ indent + "        bbExLeave();~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "        " + exceptionName + " = bbExCatch();~n"
		result :+ indent + "        " + failedName + " = 1;~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    default: bbExThrowCString(~qInvalid exception state~q);~n"
		result :+ indent + "    }~n"
		result :+ EmitBlockContents(guarded.finallyBody, indent + "    ")
		result :+ indent + "    if (" + failedName + ") bbExThrow((BBObject *)" + exceptionName + ");~n"
		If StatementReturnsOnAllPaths(guarded) Then result :+ indent + "    bbExThrowCString(~qInvalid Try/Finally control-flow state~q);~n"
		Return result + indent + "}~n"
	End Method

	Method EmitTryCatch:String(guarded:TCompilerIrTry, indent:String)
		If EmbeddedObjectTypes() Then Return EmitEmbeddedTryCatch(guarded, indent)
		If currentRoutine And currentRoutine.isIteratorMoveNext And guarded.retainedInIterator Then Return EmitIteratorTryCatch(guarded, indent)
		Local exceptionName:String = "bmx_exception_" + nextTryFinallyId
		nextTryFinallyId :+ 1
		Local result:String = indent + "{~n"
		result :+ indent + "    BBOBJECT " + exceptionName + ";~n"
		result :+ indent + "    bbExTry {~n"
		result :+ indent + "    case 0: {~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPushExState();~n"
		result :+ EmitBlockContents(guarded.body, indent + "        ")
		result :+ indent + "        bbExLeave();~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "        " + exceptionName + " = bbExCatch();~n"
		For Local catchIndex:Int = 0 Until guarded.catches.length
			Local guardedCatch:TCompilerIrCatch = guarded.catches[catchIndex]
			If catchIndex Then result :+ " else " Else result :+ indent + "        "
			result :+ "if (" + CatchCondition(guardedCatch, exceptionName) + ") {~n"
			Local catchName:String = LocalName(guardedCatch.parameterSymbolId, guardedCatch.parameterName)
			localNames.Insert(guardedCatch.parameterSymbolId, catchName)
			result :+ indent + "            " + CType(guardedCatch.parameterType, guardedCatch.source) + " " + catchName + " = (" + CType(guardedCatch.parameterType, guardedCatch.source) + ")" + exceptionName + ";~n"
			result :+ indent + "            (void)" + catchName + ";~n"
			result :+ EmitBlockContents(guardedCatch.body, indent + "            ")
			result :+ indent + "        }"
		Next
		result :+ " else {~n"
		result :+ indent + "            bbExThrow((BBObject *)" + exceptionName + ");~n"
		result :+ indent + "        }~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    default: bbExThrowCString(~qInvalid exception state~q);~n"
		result :+ indent + "    }~n"
		Return result + indent + "}~n"
	End Method

	Method EmitEmbeddedTryFinally:String(guarded:TCompilerIrTry, indent:String)
		Local tryId:Int = nextTryFinallyId
		nextTryFinallyId :+ 1
		Local frameName:String = "bmx_embedded_try" + tryId + "_frame"
		Local failedName:String = "bmx_embedded_try" + tryId + "_failed"
		Local exceptionName:String = RegisterEmbeddedExceptionRoot("pico.try.exception." + tryId, "bmx_embedded_try" + tryId + "_exception", "__pico_exception", guarded.source)
		Local result:String = indent + "{~n"
		result :+ indent + "    BMXEmbeddedExceptionFrame " + frameName + ";~n"
		result :+ indent + "    volatile int32_t " + failedName + " = 0;~n"
		result :+ indent + "    bmx_embedded_exception_enter(&" + frameName + ");~n"
		result :+ indent + "    switch (setjmp(" + frameName + ".buffer)) {~n"
		result :+ indent + "    case 0: {~n"
		Local firstBodyTemporary:Int = temporaryOrder.length
		If guarded.catches.length Then
			Local catchOnly:TCompilerIrTry = New TCompilerIrTry
			catchOnly.body = guarded.body
			catchOnly.catches = guarded.catches
			catchOnly.source = guarded.source
			result :+ EmitEmbeddedTryCatch(catchOnly, indent + "        ")
		Else
			result :+ EmitBlockContents(guarded.body, indent + "        ")
		End If
		result :+ indent + "        bmx_embedded_exception_leave();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		result :+ indent + "        " + exceptionName + " = bmx_embedded_exception_catch();~n"
		result :+ indent + "        " + failedName + " = 1;~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    }~n"
		result :+ EmitEmbeddedManagedTemporaryCleanup(firstBodyTemporary, indent + "    ")
		result :+ EmitBlockContents(guarded.finallyBody, indent + "    ")
		result :+ indent + "    if (" + failedName + ") bmx_embedded_exception_throw(" + exceptionName + ");~n"
		Return result + indent + "}~n"
	End Method

	Method EmitEmbeddedTryCatch:String(guarded:TCompilerIrTry, indent:String)
		Local tryId:Int = nextTryFinallyId
		nextTryFinallyId :+ 1
		Local frameName:String = "bmx_embedded_catch" + tryId + "_frame"
		Local exceptionName:String = RegisterEmbeddedExceptionRoot("pico.catch.exception." + tryId, "bmx_embedded_exception_" + tryId, "__pico_exception", guarded.source)
		Local result:String = indent + "{~n"
		result :+ indent + "    BMXEmbeddedExceptionFrame " + frameName + ";~n"
		result :+ indent + "    bmx_embedded_exception_enter(&" + frameName + ");~n"
		result :+ indent + "    switch (setjmp(" + frameName + ".buffer)) {~n"
		result :+ indent + "    case 0: {~n"
		Local firstBodyTemporary:Int = temporaryOrder.length
		result :+ EmitBlockContents(guarded.body, indent + "        ")
		result :+ indent + "        bmx_embedded_exception_leave();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		result :+ indent + "        " + exceptionName + " = bmx_embedded_exception_catch();~n"
		result :+ EmitEmbeddedManagedTemporaryCleanup(firstBodyTemporary, indent + "        ")
		For Local catchIndex:Int = 0 Until guarded.catches.length
			Local guardedCatch:TCompilerIrCatch = guarded.catches[catchIndex]
			If catchIndex Then result :+ " else " Else result :+ indent + "        "
			result :+ "if (" + CatchCondition(guardedCatch, exceptionName) + ") {~n"
			Local catchName:String = RegisterEmbeddedExceptionRoot(guardedCatch.parameterSymbolId, guardedCatch.parameterName, guardedCatch.parameterType, guardedCatch.source)
			result :+ indent + "            " + catchName + " = (" + CType(guardedCatch.parameterType, guardedCatch.source) + ")" + exceptionName + ".value;~n"
			result :+ indent + "            (void)" + catchName + ";~n"
			result :+ EmitBlockContents(guardedCatch.body, indent + "            ")
			result :+ indent + "        }"
		Next
		result :+ " else {~n"
		result :+ indent + "            bmx_embedded_exception_throw(" + exceptionName + ");~n"
		result :+ indent + "        }~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    }~n"
		Return result + indent + "}~n"
	End Method

	Method EmitIteratorResumeDispatch:String(block:TCompilerIrBlock, stateExpression:String, indent:String, forcedTarget:String = "")
		Local states:Int[]
		CollectIteratorResumeStates(block, states)
		If Not states.length Then Return ""
		Local result:String = indent + "switch (" + stateExpression + ") {~n"
		For Local resumeState:Int = EachIn states
			Local target:String = forcedTarget
			If Not target.length Then target = IteratorResumeTarget(block, resumeState)
			result :+ indent + "    case " + resumeState + ": "
			If target = "bmx_iterator_resume_" + resumeState Then result :+ stateExpression + " = -1; "
			result :+ "goto " + target + ";~n"
		Next
		Return result + indent + "    default: break;~n" + indent + "}~n"
	End Method

	Method EmitIteratorTryFinally:String(guarded:TCompilerIrTry, indent:String)
		If DebugEnabled() And guarded.finallyBody Then cleanupFinallyDebugDepths.Insert(guarded.finallyBody, String(debugScopeDepth))
		Local stateExpression:String = IteratorFieldExpression(currentIteratorFactory.iteratorStateFieldId)
		Local exceptionExpression:String = IteratorFieldExpression(guarded.iteratorExceptionFieldId)
		Local failedExpression:String = IteratorFieldExpression(guarded.iteratorFailedFieldId)
		Local pendingName:String = "bmx_" + SafeIdentifier(guarded.tryId) + "_pending"
		Local result:String = indent + IteratorTryEntryLabel(guarded) + ": ;~n"
		result :+ indent + "{~n"
		result :+ indent + "    if (" + stateExpression + " < 0) { " + exceptionExpression + " = (BBOBJECT)&bbNullObject; " + failedExpression + " = 0; }~n"
		result :+ indent + "    bbExTry {~n"
		result :+ indent + "    case 0: {~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPushExState();~n"
		For Local handler:TCompilerIrCatch = EachIn guarded.catches
			result :+ EmitIteratorResumeDispatch(handler.body, stateExpression, indent + "        ")
		Next
		If guarded.catches.length Then
			result :+ EmitIteratorResumeDispatch(guarded.body, stateExpression, indent + "        ", IteratorTryCatchEntryLabel(guarded))
			result :+ EmitIteratorTryCatch(guarded, indent + "        ")
		Else
			result :+ EmitIteratorResumeDispatch(guarded.body, stateExpression, indent + "        ")
			result :+ EmitBlockContents(guarded.body, indent + "        ")
		End If
		result :+ indent + "        bbExLeave();~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "        " + exceptionExpression + " = bbExCatch();~n"
		result :+ indent + "        " + failedExpression + " = 1;~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    }~n"
		result :+ EmitBlockContents(guarded.finallyBody, indent + "    ")
		result :+ indent + "    if (" + failedExpression + ") {~n"
		result :+ indent + "        BBOBJECT " + pendingName + " = " + exceptionExpression + ";~n"
		result :+ indent + "        " + exceptionExpression + " = (BBOBJECT)&bbNullObject; " + failedExpression + " = 0;~n"
		result :+ indent + "        bbExThrow((BBObject *)" + pendingName + ");~n"
		result :+ indent + "    }~n"
		result :+ indent + "    " + exceptionExpression + " = (BBOBJECT)&bbNullObject; " + failedExpression + " = 0;~n"
		Return result + indent + "}~n"
	End Method

	Method EmitIteratorTryCatch:String(guarded:TCompilerIrTry, indent:String)
		Local stateExpression:String = IteratorFieldExpression(currentIteratorFactory.iteratorStateFieldId)
		Local exceptionName:String = "bmx_" + SafeIdentifier(guarded.tryId) + "_exception"
		Local result:String = indent + IteratorTryCatchEntryLabel(guarded) + ": ;~n"
		result :+ indent + "{~n"
		result :+ indent + "    BBOBJECT " + exceptionName + ";~n"
		result :+ indent + "    bbExTry {~n"
		result :+ indent + "    case 0: {~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPushExState();~n"
		result :+ EmitIteratorResumeDispatch(guarded.body, stateExpression, indent + "        ")
		result :+ EmitBlockContents(guarded.body, indent + "        ")
		result :+ indent + "        bbExLeave();~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		If DebugEnabled() Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "        " + exceptionName + " = bbExCatch();~n"
		For Local catchIndex:Int = 0 Until guarded.catches.length
			Local guardedCatch:TCompilerIrCatch = guarded.catches[catchIndex]
			If catchIndex Then result :+ " else " Else result :+ indent + "        "
			result :+ "if (" + CatchCondition(guardedCatch, exceptionName) + ") {~n"
			Local catchName:String = LocalName(guardedCatch.parameterSymbolId, guardedCatch.parameterName)
			Local retainedCatch:Int = IteratorBlockContainsResumeState(guardedCatch.body)
			If retainedCatch Then catchName = SymbolName(guardedCatch.parameterSymbolId, guardedCatch.parameterName)
			localNames.Insert(guardedCatch.parameterSymbolId, catchName)
			If retainedCatch Then
				result :+ indent + "            " + catchName + " = (" + CType(guardedCatch.parameterType, guardedCatch.source) + ")" + exceptionName + ";~n"
			Else
				result :+ indent + "            " + CType(guardedCatch.parameterType, guardedCatch.source) + " " + catchName + " = (" + CType(guardedCatch.parameterType, guardedCatch.source) + ")" + exceptionName + ";~n"
			End If
			result :+ indent + "            (void)" + catchName + ";~n"
			result :+ EmitBlockContents(guardedCatch.body, indent + "            ")
			result :+ indent + "        }"
		Next
		result :+ " else {~n"
		result :+ indent + "            bbExThrow((BBObject *)" + exceptionName + ");~n"
		result :+ indent + "        }~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    }~n"
		Return result + indent + "}~n"
	End Method

	Method IteratorBlockContainsResumeState:Int(block:TCompilerIrBlock)
		Local states:Int[]
		CollectIteratorResumeStates(block, states)
		Return states.length > 0
	End Method

	Method EmitForRangeValue:String(expression:TCompilerIrExpression, variableType:String, source:TCompilerSourceLocation)
		Return "((" + CType(variableType, source) + ")(" + EmitExpression(expression) + "))"
	End Method

	Method RegisterLoopDebugDepth(loopId:String)
		If Not DebugEnabled() Then Return
		Local depth:String = String(debugScopeDepth)
		loopContinueDebugDepths.Insert(loopId, depth)
		loopExitDebugDepths.Insert(loopId, depth)
	End Method

	Method EmitLoopDebugLeaves:String(depths:TMap, loopId:String, indent:String, currentDepth:Int = -1)
		If Not DebugEnabled() Or Not depths Then Return ""
		Local targetValue:String = String(depths.ValueForKey(loopId))
		If Not targetValue Then Return ""
		Local targetDepth:Int = Int(targetValue)
		If currentDepth < 0 Then currentDepth = debugScopeDepth
		Return EmitDebugLeaves(currentDepth - targetDepth, indent)
	End Method

	Method RegisterCleanupDebugDepth(resources:TCompilerIrUsingResource[])
		If Not DebugEnabled() Then Return
		For Local resource:TCompilerIrUsingResource = EachIn resources
			If resource And resource.variable Then cleanupResourceDebugDepths.Insert(resource.variable.symbolId, String(debugScopeDepth))
		Next
	End Method

	Method CleanupRestoredDebugDepth:Int(cleanupSteps:TCompilerIrCleanupStep[])
		Local depth:Int = debugScopeDepth
		If Not DebugEnabled() Then Return depth
		For Local cleanupStep:TCompilerIrCleanupStep = EachIn cleanupSteps
			If Not cleanupStep Then Continue
			If cleanupStep.usingResources.length And cleanupStep.usingResources[0] And cleanupStep.usingResources[0].variable Then
				Local resourceDepth:String = String(cleanupResourceDebugDepths.ValueForKey(cleanupStep.usingResources[0].variable.symbolId))
				If resourceDepth Then depth = Int(resourceDepth)
			End If
			If cleanupStep.finallyBody Then
				Local finallyDepth:String = String(cleanupFinallyDebugDepths.ValueForKey(cleanupStep.finallyBody))
				If finallyDepth Then depth = Int(finallyDepth)
			End If
		Next
		Return depth
	End Method

	Function LoopContinueLabel:String(loopId:String)
		Return "bmx_" + loopId + "_continue"
	End Function

	Function LoopExitLabel:String(loopId:String)
		Return "bmx_" + loopId + "_exit"
	End Function

	Method EmitCondition:String(expression:TCompilerIrExpression)
		Local emitted:String = EmitExpression(expression)
		If HasEnclosingParentheses(emitted) Then Return emitted[1..emitted.length - 1]
		Return emitted
	End Method

	Function HasEnclosingParentheses:Int(value:String)
		If value.length < 2 Or value[0] <> Asc("(") Or value[value.length - 1] <> Asc(")") Then Return False
		Local depth:Int
		For Local index:Int = 0 Until value.length
			Select value[index]
				Case Asc("(")
					depth :+ 1
				Case Asc(")")
					depth :- 1
					If depth < 0 Or (depth = 0 And index < value.length - 1) Then Return False
			End Select
		Next
		Return depth = 0
	End Function

	Method CaptureExpression:TCompilerCCapturedExpression(expression:TCompilerIrExpression, condition:Int = False)
		Local previousScope:TCompilerCNativeStringScope = nativeStringScope
		Local captured:TCompilerCCapturedExpression = New TCompilerCCapturedExpression
		captured.nativeStrings = New TCompilerCNativeStringScope
		nativeStringScope = captured.nativeStrings
		If condition Then captured.expression = EmitCondition(expression) Else captured.expression = EmitExpression(expression)
		nativeStringScope = previousScope
		Return captured
	End Method

	Method EmitNativeStringPrelude:String(scope:TCompilerCNativeStringScope, indent:String)
		If Not scope Then Return ""
		Local result:String
		For Local index:Int = 0 Until scope.names.length
			result :+ indent + "BBBYTE *" + scope.names[index] + " = (BBBYTE *)bbStringToCString(" + scope.values[index] + ");~n"
		Next
		Return result
	End Method

	Method EmitNativeStringCleanup:String(scope:TCompilerCNativeStringScope, indent:String)
		If Not scope Then Return ""
		Local result:String
		For Local index:Int = scope.names.length - 1 To 0 Step -1
			result :+ indent + "bbMemFree(" + scope.names[index] + ");~n"
		Next
		Return result
	End Method
End Type
