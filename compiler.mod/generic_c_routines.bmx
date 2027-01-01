' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"
Import "generic_c_types.bmx"
Import "generic_c_closures.bmx"
Import "generic_c_declarations.bmx"
Import "generic_c_iterators.bmx"
Import "generic_c_statements.bmx"

Type TGenericCRoutines
	Function EmitClosureLiteralSupport:String(ownerMethod:TCompilerGenericMethodIr, body:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local literals:TGenericTemplateNode[]
		Local literalParents:TMap = New TMap
		TGenericCClosures.CollectClosureLiteralHierarchy(body, Null, New TMap, literals, literalParents)
		If Not literals.length Then Return ""
		Local routines:TCompilerGenericMethodIr[] = New TCompilerGenericMethodIr[literals.length]
		Local routinesByLiteral:TMap = New TMap
		Local result:String
		For Local index:Int = 0 Until literals.length
			Local lexicalOwner:TCompilerGenericMethodIr = ownerMethod
			Local parentLiteral:TGenericTemplateNode = TGenericTemplateNode(literalParents.ValueForKey(literals[index]))
			If parentLiteral Then lexicalOwner = TCompilerGenericMethodIr(routinesByLiteral.ValueForKey(parentLiteral))
			routines[index] = TGenericCClosures.ClosureLiteralIr(lexicalOwner, literals[index], ir, diagnostics)
			If Not routines[index] Then Continue
			routinesByLiteral.Insert(literals[index], routines[index])
			Local parameters:String
			If routines[index].isClosureInvoke Then parameters = "BBOBJECT environment"
			For Local parameter:TGenericTemplateValueParameter = EachIn routines[index].parameters
				If parameters.length Then parameters :+ ", "
				parameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
			Next
			If Not parameters.length Then parameters = "void"
			result :+ TGenericCTypes.CFunctionDeclaration(routines[index].returnType, routines[index].abiName, parameters, ir, "static ") + ";~n"
		Next
		Local environments:TCompilerGenericClosureEnvironmentIr[]
		Local directRoutines:TCompilerGenericMethodIr[]
		For Local index:Int = 0 Until literals.length
			If Not literalParents.Contains(literals[index]) And routines[index] Then directRoutines :+ [routines[index]]
		Next
		TGenericCClosures.BuildClosureEnvironment(ownerMethod, directRoutines, ir, diagnostics)
		For Local environment:TCompilerGenericClosureEnvironmentIr = EachIn ownerMethod.closureEnvironments
			environments :+ [environment]
		Next
		For Local ownerIndex:Int = 0 Until literals.length
			If Not routines[ownerIndex] Then Continue
			directRoutines = New TCompilerGenericMethodIr[0]
			For Local childIndex:Int = 0 Until literals.length
				If literalParents.ValueForKey(literals[childIndex]) = literals[ownerIndex] And routines[childIndex] Then directRoutines :+ [routines[childIndex]]
			Next
			If directRoutines.length Then
				TGenericCClosures.BuildClosureEnvironment(routines[ownerIndex], directRoutines, ir, diagnostics)
				For Local nestedEnvironment:TCompilerGenericClosureEnvironmentIr = EachIn routines[ownerIndex].closureEnvironments
					environments :+ [nestedEnvironment]
				Next
			End If
		Next
		For Local environment:TCompilerGenericClosureEnvironmentIr = EachIn environments
			result = TGenericCClosures.EmitClosureEnvironmentSupport(environment, ir) + result
		Next
		For Local index:Int = 0 Until literals.length
			If Not routines[index] Then Continue
			Local lexicalOwner:TCompilerGenericMethodIr = ownerMethod
			Local parentLiteral:TGenericTemplateNode = TGenericTemplateNode(literalParents.ValueForKey(literals[index]))
			If parentLiteral Then lexicalOwner = TCompilerGenericMethodIr(routinesByLiteral.ValueForKey(parentLiteral))
			result :+ TGenericCClosures.EmitBoundMethodReceiverSupport(lexicalOwner, literals[index], routines[index], ir, diagnostics)
		Next
		For Local index:Int = 0 Until literals.length
			If Not routines[index] Then Continue
			If routines[index].isClosureInvoke And Not routines[index].closureCaptures.length Then result :+ "static BBClosure " + routines[index].abiName + "_value = { { &bbObjectClass }, (BBFuncPtr)&" + routines[index].abiName + ", (BBOBJECT)&bbNullObject };~n"
		Next
		result :+ "~n"
		For Local routine:TCompilerGenericMethodIr = EachIn routines
			If Not routine Then Continue
			Local parameters:String
			If routine.isClosureInvoke Then parameters = "BBOBJECT environment"
			For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
				If parameters.length Then parameters :+ ", "
				parameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
			Next
			If Not parameters.length Then parameters = "void"
			If TGenericCIterators.GenericNodeContainsYield(routine.body) Then
				result :+ EmitGenericIteratorRoutineImplementation(ir, routine, parameters, diagnostics, "static ") + "~n"
				Continue
			End If
			result :+ TGenericCStatements.EmitGenericGdbLineDirective(routine.source, ir, "") + TGenericCTypes.CFunctionDeclaration(routine.returnType, routine.abiName, parameters, ir, "static ") + " {~n"
			If routine.isClosureInvoke And Not routine.closureCaptures.length Then result :+ "    (void)environment;~n"
			For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
				result :+ "    (void)" + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n"
			Next
			result :+ TGenericCStatements.EmitBody(routine.body, ir, routine, diagnostics) + "}~n~n"
		Next
		Return result
	End Function

	Function EmitLocalRoutineSupport:String(ownerMethod:TCompilerGenericMethodIr, body:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local signatures:TGenericTemplateNode[]
		TGenericCClosures.CollectLocalRoutineSignatures(body, New TMap, signatures)
		Local routines:TCompilerGenericMethodIr[] = New TCompilerGenericMethodIr[signatures.length]
		Local result:String = TGenericCClosures.EmitRoutineGlobalStorage(body, ir, diagnostics, New TMap)
		For Local index:Int = 0 Until signatures.length
			routines[index] = TGenericCClosures.LocalRoutineIr(ownerMethod, signatures[index], ir, diagnostics)
			If Not routines[index] Then Continue
			Local parameters:String
			If routines[index].receiverType Then
				parameters :+ TGenericCDeclarations.RoutineReceiverCType(routines[index], ir)
			Else If Not routines[index].parameters.length Then
				parameters :+ "void"
			End If
			If routines[index].parameters.length Then
				For Local parameterIndex:Int = 0 Until routines[index].parameters.length
					If parameterIndex Or routines[index].receiverType Then parameters :+ ", "
					parameters :+ TGenericCTypes.CValueDeclaration(routines[index].parameters[parameterIndex].semanticType, "", ir, routines[index].parameters[parameterIndex].passingMode)
				Next
			End If
			result :+ TGenericCTypes.CFunctionDeclaration(routines[index].returnType, routines[index].abiName, parameters, ir, "static ") + ";~n"
		Next
		result :+ "~n"
		For Local routine:TCompilerGenericMethodIr = EachIn routines
			If Not routine Then Continue
			Local parameters:String
			If routine.receiverType Then
				parameters :+ TGenericCDeclarations.RoutineReceiverCType(routine, ir) + " self"
			Else If Not routine.parameters.length Then
				parameters :+ "void"
			End If
			If routine.parameters.length Then
				For Local index:Int = 0 Until routine.parameters.length
					If index Or routine.receiverType Then parameters :+ ", "
					parameters :+ TGenericCTypes.CValueDeclaration(routine.parameters[index].semanticType, TCompilerAbiNamer.Sanitize(routine.parameters[index].name), ir, routine.parameters[index].passingMode)
				Next
			End If
			result :+ TGenericCStatements.EmitGenericGdbLineDirective(routine.source, ir, "") + TGenericCTypes.CFunctionDeclaration(routine.returnType, routine.abiName, parameters, ir, "static ") + " {~n"
			If routine.receiverType Then result :+ "    (void)self;~n"
			For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
				result :+ "    (void)" + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n"
			Next
			result :+ TGenericCStatements.EmitBody(routine.body, ir, routine, diagnostics)
			result :+ "}~n~n"
		Next
		Return result + EmitClosureLiteralSupport(ownerMethod, body, ir, diagnostics)
	End Function

	Function EmitGenericIteratorRoutineImplementation:String(ir:TCompilerGenericSpecializationIr, routine:TCompilerGenericMethodIr, routineParameters:String, diagnostics:TCompilerDiagnostic[] Var, factoryPrefix:String = "")
		Local iteratorInterface:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(routine.returnType, ir)
		If Not iteratorInterface Or iteratorInterface.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_INTERFACE Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3085", TBccMessages.GenericYieldingRoutineRequiresClosedGenericIteratorInterfaceReturnType())]
			Return ""
		End If
		Local iteratorMethods:TCompilerGenericMethodIr[] = TCompilerGenericSpecializationLowerer.EffectiveInterfaceMethods(iteratorInterface, ir, diagnostics)
		Local currentMethod:TCompilerGenericMethodIr
		For Local requirement:TCompilerGenericMethodIr = EachIn iteratorMethods
			If requirement.name.ToLower() = "current" Then currentMethod = requirement
		Next
		If Not currentMethod Or Not currentMethod.returnType Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3085", TBccMessages.GenericIteratorInterfaceCurrentValueContract())]
			Return ""
		End If
		For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
			If parameter.passingMode = PARAMETER_PASS_VAR Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3085", TBccMessages.GenericYieldingRoutinesRetainVarParameters())]
				Return ""
			End If
		Next

		Local stateAbi:String = routine.abiName + "_iterator"
		Local moveNextName:String = stateAbi + "_MoveNext"
		Local currentName:String = stateAbi + "_Current"
		Local closeName:String = stateAbi + "_Close"
		Local declarations:TGenericTemplateNode[]
		TGenericCIterators.CollectGenericIteratorLocals(routine.body, declarations, New TMap)
		Local iteratorLoops:TGenericTemplateNode[]
		TGenericCIterators.CollectGenericIteratorLoops(routine.body, iteratorLoops, New TMap)
		Local ownedCleanups:TGenericTemplateNode[]
		TGenericCIterators.CollectGenericIteratorOwnedCleanups(routine.body, ownedCleanups, New TMap)
		Local retainedTries:TGenericTemplateNode[]
		TGenericCIterators.CollectGenericIteratorRetainedTries(routine.body, retainedTries, New TMap)
		Local states:Int[]
		Local nextState:Int = 1
		TGenericCIterators.AssignGenericIteratorResumeStates(routine.body, nextState, states)

		Local interfaces:TGenericSpecializationNode[]
		Local hasClose:Int
		TGenericCIterators.CollectGenericIteratorInterfaces(iteratorInterface, ir, interfaces, New TMap, hasClose, diagnostics)
		If iteratorInterface.readableAbiName.ToLower().Contains("icloseableiterator") Then hasClose = True
		Local result:TStringBuilder = New TStringBuilder(8192)
		result.Append("struct " + stateAbi + "_obj {~n    BBObject object;~n    BBINT state;~n    " + TGenericCTypes.CValueDeclaration(currentMethod.returnType, "current", ir) + ";~n")
		If routine.isClosureInvoke Then result.Append("    BBOBJECT incoming_closure_environment;~n")
		For Local environment:TCompilerGenericClosureEnvironmentIr = EachIn routine.closureEnvironments
			result.Append("    BBOBJECT " + TGenericCIterators.GenericIteratorClosureEnvironmentFieldName(environment) + ";~n")
		Next
		If routine.receiverType Then result.Append("    " + TGenericCTypes.CValueDeclaration(routine.receiverType, "receiver", ir) + ";~n")
		For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
			result.Append("    " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "parameter_" + TCompilerAbiNamer.Sanitize(parameter.name), ir) + ";~n")
		Next
		For Local declaration:TGenericTemplateNode = EachIn declarations
			If declaration.semanticType And declaration.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
				result.Append("    " + TGenericCTypes.CStorageDeclaration(declaration.semanticType, TGenericCIterators.GenericIteratorLocalFieldName(declaration), ir) + ";~n")
			Else
				result.Append("    " + TGenericCTypes.CValueDeclaration(declaration.semanticType, TGenericCIterators.GenericIteratorLocalFieldName(declaration), ir) + ";~n")
			End If
		Next
		For Local iteratorLoop:TGenericTemplateNode = EachIn iteratorLoops
			Local prefix:String = TGenericCIterators.GenericIteratorLoopFieldPrefix(iteratorLoop)
			If iteratorLoop.valueText = "eachin-array" Then
				result.Append("    " + TGenericCTypes.CValueDeclaration(iteratorLoop.children[1].semanticType, prefix + "_collection", ir) + ";~n")
				result.Append("    BBUINT " + prefix + "_index;~n")
				result.Append("    " + TGenericCTypes.CValueDeclaration(iteratorLoop.children[1].semanticType.elementType, prefix + "_element", ir) + ";~n")
			Else If iteratorLoop.valueText = "eachin-static-array" Then
				result.Append("    " + TGenericCTypes.CValueDeclaration(iteratorLoop.children[1].semanticType, prefix + "_collection", ir) + ";~n")
				result.Append("    BBUINT " + prefix + "_index;~n")
				result.Append("    " + TGenericCTypes.CValueDeclaration(iteratorLoop.children[1].semanticType.elementType, prefix + "_element", ir) + ";~n")
			Else If iteratorLoop.valueText = "eachin-string" Then
				result.Append("    BBSTRING " + prefix + "_collection;~n")
				result.Append("    BBUINT " + prefix + "_index;~n")
				result.Append("    BBINT " + prefix + "_element;~n")
			Else If iteratorLoop.valueText = "eachin-iterable" Or iteratorLoop.valueText = "eachin-iterator" Then
				result.Append("    BBOBJECT " + prefix + "_collection;~n")
				result.Append("    BBOBJECT " + prefix + "_iterator;~n")
				result.Append("    BBOBJECT " + prefix + "_closeable;~n")
			Else If iteratorLoop.valueText = "eachin-object-enumerator" Then
				result.Append("    " + TGenericCTypes.CValueDeclaration(iteratorLoop.children[1].semanticType, prefix + "_collection", ir) + ";~n")
				result.Append("    " + TGenericCTypes.CValueDeclaration(iteratorLoop.children[2].semanticType, prefix + "_iterator", ir) + ";~n")
				result.Append("    BBOBJECT " + prefix + "_closeable;~n")
			End If
		Next
		For Local retainedTry:TGenericTemplateNode = EachIn retainedTries
			If TGenericCIterators.GenericTryFinallyBody(retainedTry) Then
				Local prefix:String = TGenericCIterators.GenericIteratorTryPrefix(retainedTry)
				result.Append("    BBOBJECT " + prefix + "_exception;~n")
				result.Append("    BBINT " + prefix + "_failed;~n")
			End If
		Next
		result.Append("};~n")
		result.Append("static BBINT " + moveNextName + "(BBOBJECT receiver);~n")
		result.Append("static " + TGenericCTypes.CFunctionDeclaration(currentMethod.returnType, currentName, "BBOBJECT receiver", ir) + ";~n")
		result.Append("static void " + closeName + "(BBOBJECT receiver);~n")
		Local vdefName:String = stateAbi + "_interface_vdef"
		If hasClose Then result.Append("struct " + vdefName + "_close_methods { void (*m_Close)(BBOBJECT); };~n")
		result.Append("struct " + vdefName + " {~n")
		For Local index:Int = 0 Until interfaces.length
			result.Append("    struct " + interfaces[index].readableAbiName + "_methods interface_" + index + ";~n")
		Next
		If hasClose Then result.Append("    struct " + vdefName + "_close_methods close_interface;~n")
		result.Append("};~nstatic struct BBInterfaceOffsets " + stateAbi + "_interface_offsets[] = {~n")
		For Local index:Int = 0 Until interfaces.length
			result.Append("    { (BBINTERFACE)&" + interfaces[index].readableAbiName + "_ifc, offsetof(struct " + vdefName + ", interface_" + index + ") },~n")
		Next
		If hasClose Then result.Append("    { (BBINTERFACE)&brl_blitz_ICloseable_ifc, offsetof(struct " + vdefName + ", close_interface) },~n")
		result.Append("};~nstatic struct " + vdefName + " " + stateAbi + "_interface_vtable = {~n")
		For Local interfaceNode:TGenericSpecializationNode = EachIn interfaces
			Local requirements:TCompilerGenericMethodIr[] = TCompilerGenericSpecializationLowerer.EffectiveInterfaceMethods(interfaceNode, ir, diagnostics)
			result.Append("    { ")
			If Not requirements.length Then result.Append("0")
			For Local index:Int = 0 Until requirements.length
				If index Then result.Append(", ")
				Local requirement:TCompilerGenericMethodIr = requirements[index]
				Local targetName:String
				Select requirement.name.ToLower()
					Case "movenext"; targetName = moveNextName
					Case "current"; targetName = currentName
				End Select
				Local parameters:String = "BBOBJECT"
				For Local parameter:TGenericTemplateValueParameter = EachIn requirement.parameters
					parameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
				Next
				If targetName.length Then result.Append("(" + TGenericCTypes.CFunctionPointerDeclaration(requirement.returnType, "", parameters, ir) + ")" + targetName) Else result.Append("0")
			Next
			result.Append(" },~n")
		Next
		If hasClose Then result.Append("    { (void (*)(BBOBJECT))" + closeName + " },~n")
		result.Append("};~nstatic struct BBInterfaceTable " + stateAbi + "_itable = { " + stateAbi + "_interface_offsets, &" + stateAbi + "_interface_vtable, " + (interfaces.length + hasClose) + " };~n")
		Local lastFieldName:String = "current"
		If routine.isClosureInvoke Then lastFieldName = "incoming_closure_environment"
		If routine.closureEnvironments.length Then lastFieldName = TGenericCIterators.GenericIteratorClosureEnvironmentFieldName(routine.closureEnvironments[routine.closureEnvironments.length - 1])
		If routine.receiverType Then lastFieldName = "receiver"
		If routine.parameters.length Then lastFieldName = "parameter_" + TCompilerAbiNamer.Sanitize(routine.parameters[routine.parameters.length - 1].name)
		If declarations.length Then lastFieldName = TGenericCIterators.GenericIteratorLocalFieldName(declarations[declarations.length - 1])
		If iteratorLoops.length Then
			Local lastLoop:TGenericTemplateNode = iteratorLoops[iteratorLoops.length - 1]
			If lastLoop.valueText = "eachin-array" Or lastLoop.valueText = "eachin-string" Or lastLoop.valueText = "eachin-static-array" Then lastFieldName = TGenericCIterators.GenericIteratorLoopFieldPrefix(lastLoop) + "_element" Else lastFieldName = TGenericCIterators.GenericIteratorLoopFieldPrefix(lastLoop) + "_closeable"
		End If
		For Local retainedTryIndex:Int = retainedTries.length - 1 To 0 Step -1
			If TGenericCIterators.GenericTryFinallyBody(retainedTries[retainedTryIndex]) Then
				lastFieldName = TGenericCIterators.GenericIteratorTryPrefix(retainedTries[retainedTryIndex]) + "_failed"
				Exit
			End If
		Next
		Local objectSize:String = "offsetof(struct " + stateAbi + "_obj, " + lastFieldName + ") - offsetof(struct " + stateAbi + "_obj, state) + sizeof(((struct " + stateAbi + "_obj *)0)->" + lastFieldName + ")"
		result.Append("static BBClass " + stateAbi + "_class;~n")
		result.Append("static void " + stateAbi + "_ctor(BBOBJECT receiver) {~n    struct " + stateAbi + "_obj *state = (struct " + stateAbi + "_obj *)receiver;~n    receiver->clas = &" + stateAbi + "_class;~n    state->state = 0;~n    state->current = " + TGenericCTypes.DefaultValue(currentMethod.returnType, ir) + ";~n")
		If routine.isClosureInvoke Then result.Append("    state->incoming_closure_environment = (BBOBJECT)&bbNullObject;~n")
		For Local environment:TCompilerGenericClosureEnvironmentIr = EachIn routine.closureEnvironments
			result.Append("    state->" + TGenericCIterators.GenericIteratorClosureEnvironmentFieldName(environment) + " = (BBOBJECT)&bbNullObject;~n")
		Next
		If routine.receiverType Then result.Append("    state->receiver = " + TGenericCTypes.DefaultValue(routine.receiverType, ir) + ";~n")
		For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
			result.Append("    state->parameter_" + TCompilerAbiNamer.Sanitize(parameter.name) + " = " + TGenericCTypes.DefaultValue(parameter.semanticType, ir) + ";~n")
		Next
		For Local declaration:TGenericTemplateNode = EachIn declarations
			If declaration.semanticType And declaration.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
				result.Append(TGenericCStatements.EmitGenericStaticArrayInitialization(declaration.semanticType, "state->" + TGenericCIterators.GenericIteratorLocalFieldName(declaration), ir, "    "))
			Else
				result.Append("    state->" + TGenericCIterators.GenericIteratorLocalFieldName(declaration) + " = " + TGenericCTypes.DefaultValue(declaration.semanticType, ir) + ";~n")
			End If
		Next
		For Local iteratorLoop:TGenericTemplateNode = EachIn iteratorLoops
			Local prefix:String = TGenericCIterators.GenericIteratorLoopFieldPrefix(iteratorLoop)
			result.Append("    state->" + prefix + "_collection = " + TGenericCTypes.DefaultValue(iteratorLoop.children[1].semanticType, ir) + ";~n")
			If iteratorLoop.valueText = "eachin-array" Or iteratorLoop.valueText = "eachin-string" Or iteratorLoop.valueText = "eachin-static-array" Then
				result.Append("    state->" + prefix + "_index = 0;~n")
				If iteratorLoop.valueText = "eachin-string" Then result.Append("    state->" + prefix + "_element = 0;~n") Else result.Append("    state->" + prefix + "_element = " + TGenericCTypes.DefaultValue(iteratorLoop.children[1].semanticType.elementType, ir) + ";~n")
			Else
				If iteratorLoop.valueText = "eachin-iterable" Or iteratorLoop.valueText = "eachin-iterator" Then
					result.Append("    state->" + prefix + "_collection = (BBOBJECT)&bbNullObject;~n")
					result.Append("    state->" + prefix + "_iterator = (BBOBJECT)&bbNullObject;~n")
				Else
					result.Append("    state->" + prefix + "_iterator = " + TGenericCTypes.DefaultValue(iteratorLoop.children[2].semanticType, ir) + ";~n")
				End If
				result.Append("    state->" + prefix + "_closeable = (BBOBJECT)&bbNullObject;~n")
			End If
		Next
		For Local retainedTry:TGenericTemplateNode = EachIn retainedTries
			If TGenericCIterators.GenericTryFinallyBody(retainedTry) Then
				Local prefix:String = TGenericCIterators.GenericIteratorTryPrefix(retainedTry)
				result.Append("    state->" + prefix + "_exception = (BBOBJECT)&bbNullObject;~n")
				result.Append("    state->" + prefix + "_failed = 0;~n")
			End If
		Next
		result.Append("}~n")
		result.Append("static BBClass " + stateAbi + "_class = {~n    &bbObjectClass, bbObjectFree, 0, sizeof(struct " + stateAbi + "_obj),~n    " + stateAbi + "_ctor, bbObjectDtor, bbObjectToString, bbObjectCompare, bbObjectSendMessage, bbObjectHashCode, bbObjectEquals,~n    &" + stateAbi + "_itable, 0, " + objectSize + ", 0, offsetof(struct " + stateAbi + "_obj, state)~n};~n")

		routine.isIteratorRoutine = True
		routine.iteratorStateAbiName = stateAbi
		routine.iteratorStateExpression = "state"
		If routine.receiverType Then routine.iteratorSelfExpression = "state->receiver"
		Local locals:TMap = New TMap
		For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
			locals.Insert(parameter.name.ToLower(), "state->parameter_" + TCompilerAbiNamer.Sanitize(parameter.name))
		Next
		For Local ownedCleanup:TGenericTemplateNode = EachIn ownedCleanups
			routine.iteratorRetainedCleanupIdentities.Insert(ownedCleanup.identity, ownedCleanup)
		Next
		Local ownsResources:Int = ownedCleanups.length > 0
		routine.iteratorOwnsResources = ownsResources
		result.Append("static BBINT " + moveNextName + "(BBOBJECT receiver) {~n    struct " + stateAbi + "_obj *state = (struct " + stateAbi + "_obj *)receiver;~n")
		If routine.isClosureInvoke Then
			result.Append("    BBOBJECT environment = state->incoming_closure_environment;~n")
			For Local routineCapture:TCompilerGenericClosureCaptureIr = EachIn routine.closureCaptures
				Local capture:TCompilerGenericClosureCaptureIr = TGenericCClosures.ClosureCaptureForName(routine, routineCapture.name)
				If capture Then locals.Insert(capture.name.ToLower(), TGenericCClosures.ClosureCaptureExpression(routine, capture))
			Next
		End If
		For Local environment:TCompilerGenericClosureEnvironmentIr = EachIn routine.closureEnvironments
			result.Append("    struct " + environment.abiName + "_obj *" + environment.localName + " = (struct " + environment.abiName + "_obj *)state->" + TGenericCIterators.GenericIteratorClosureEnvironmentFieldName(environment) + ";~n")
		Next
		If routine.closureEnvironment Then
			For Local capture:TCompilerGenericClosureCaptureIr = EachIn routine.closureEnvironment.captures
				locals.Insert(capture.name.ToLower(), TGenericCClosures.ClosureEnvironmentField(routine.closureEnvironment, capture))
			Next
		End If
		If ownsResources Then
			result.Append("    BBOBJECT bmx_iterator_exception = (BBOBJECT)&bbNullObject;~n    BBINT bmx_iterator_failed = 0;~n    bbExTry {~n    case 0: {~n")
			If ir.specialization.debugInstrumentation Then result.Append("        bbOnDebugPushExState();~n")
		End If
		Local moveIndent:String = "    "
		If ownsResources Then moveIndent = "        "
		result.Append(moveIndent + "switch (state->state) {~n" + moveIndent + "    case 0: state->state = -1; break;~n")
		For Local resumeState:Int = EachIn states
			Local resumeTarget:String = TGenericCIterators.GenericIteratorResumeTarget(routine.body, resumeState)
			result.Append(moveIndent + "    case " + resumeState + ": ")
			If resumeTarget = "bmx_iterator_resume_" + resumeState Then result.Append("state->state = -1; ")
			result.Append("goto " + resumeTarget + ";~n")
		Next
		result.Append(moveIndent + "    default:")
		If ownsResources Then
			result.Append(" bbExLeave();")
			If ir.specialization.debugInstrumentation Then result.Append(" bbOnDebugPopExState();")
		End If
		result.Append(" return 0;~n" + moveIndent + "}~n")
		result.Append(TGenericCStatements.EmitSequentialBlock(routine.body, ir, routine, diagnostics, locals, moveIndent))
		result.Append(moveIndent + "state->state = -1;~n")
		If ownsResources Then
			result.Append(moveIndent + "bbExLeave();~n")
			If ir.specialization.debugInstrumentation Then result.Append(moveIndent + "bbOnDebugPopExState();~n")
			result.Append(moveIndent + "return 0;~n    } break;~n    case 1: {~n")
			If ir.specialization.debugInstrumentation Then result.Append("        bbOnDebugPopExState();~n")
			result.Append("        bmx_iterator_exception = bbExCatch();~n        bmx_iterator_failed = 1;~n    } break;~n    }~n")
			result.Append(TGenericCStatements.EmitGenericIteratorOwnedCleanup(ownedCleanups, ir, routine, diagnostics, locals, "    "))
			result.Append("    if (bmx_iterator_failed) bbExThrow((BBObject *)bmx_iterator_exception);~n    return 0;~n}~n")
		Else
			result.Append(moveIndent + "return 0;~n}~n")
		End If
		result.Append("static " + TGenericCTypes.CFunctionDeclaration(currentMethod.returnType, currentName, "BBOBJECT receiver", ir) + " { return ((struct " + stateAbi + "_obj *)receiver)->current; }~n")
		result.Append("static void " + closeName + "(BBOBJECT receiver) { struct " + stateAbi + "_obj *state = (struct " + stateAbi + "_obj *)receiver;~n")
		Local iteratorYields:TGenericTemplateNode[]
		TGenericCIterators.CollectGenericIteratorYields(routine.body, iteratorYields)
		If iteratorYields.length Then
			result.Append("    switch (state->state) {~n")
			For Local yielded:TGenericTemplateNode = EachIn iteratorYields
				result.Append("        case " + yielded.valueText + ":~n            state->state = -1;~n")
				If yielded.children.length = 2 Then result.Append(TGenericCStatements.EmitGenericIteratorCloseCleanupEdges(yielded.children[1], 0, ir, routine, diagnostics, locals, "            "))
				result.Append("            break;~n")
			Next
			result.Append("        default: state->state = -1; break;~n    }~n")
		Else
			result.Append("    state->state = -1;~n")
		End If
		result.Append(TGenericCStatements.EmitGenericIteratorOwnedCleanup(ownedCleanups, ir, routine, diagnostics, locals, "    "))
		result.Append("}~n")
		result.Append(TGenericCStatements.EmitGenericGdbLineDirective(routine.source, ir, "") + TGenericCTypes.CFunctionDeclaration(routine.returnType, routine.abiName, routineParameters, ir, factoryPrefix) + " {~n")
		If TGenericCDeclarations.HasThreadedStaticFields(ir) Then result.Append("    " + TGenericCDeclarations.ThreadInitializationName(ir) + "();~n")
		result.Append("    struct " + stateAbi + "_obj *state = (struct " + stateAbi + "_obj *)bbObjectNew(&" + stateAbi + "_class);~n    state->state = 0;~n")
		If routine.isClosureInvoke Then result.Append("    state->incoming_closure_environment = environment;~n")
		For Local environment:TCompilerGenericClosureEnvironmentIr = EachIn routine.closureEnvironments
			If environment = routine.closureEnvironment Then
				result.Append("    struct " + environment.abiName + "_obj *" + environment.localName + " = " + environment.abiName + "_new();~n")
				result.Append("    state->" + TGenericCIterators.GenericIteratorClosureEnvironmentFieldName(environment) + " = (BBOBJECT)" + environment.localName + ";~n")
				If environment.parent Then result.Append("    " + environment.localName + "->" + environment.parentFieldName + " = environment;~n")
			End If
		Next
		If routine.receiverType Then result.Append("    state->receiver = self;~n")
		For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
			result.Append("    state->parameter_" + TCompilerAbiNamer.Sanitize(parameter.name) + " = " + TCompilerAbiNamer.Sanitize(parameter.name) + ";~n")
		Next
		If routine.closureEnvironment Then
			For Local capture:TCompilerGenericClosureCaptureIr = EachIn routine.closureEnvironment.captures
				Local fieldExpression:String = TGenericCClosures.ClosureEnvironmentField(routine.closureEnvironment, capture)
				If capture.isSelf Then
					If routine.receiverType Then result.Append("    " + fieldExpression + " = self;~n")
				Else If capture.isParameter Then
					result.Append("    " + fieldExpression + " = " + TCompilerAbiNamer.Sanitize(capture.name) + ";~n")
				End If
			Next
		End If
		result.Append("    return (" + TGenericCTypes.CType(routine.returnType, ir) + ")state;~n}~n")
		Return result.ToString()
	End Function

	Function DynamicImplementationAdapterName:String(ir:TCompilerGenericSpecializationIr, dispatcher:TGenericSpecializationNode)
		If Not ir Or Not ir.routine Or Not dispatcher Then Return ""
		Return ir.routine.abiName + "_dynamic_adapter_" + dispatcher.identityDigest[..16]
	End Function

	Function EmitDynamicImplementationRegistrations:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Or Not ir.routine Or Not ir.dynamicDispatchers.length Then Return ""
		Local ownerAbi:String = RoutineReceiverOwnerAbiName(ir)
		If Not ownerAbi.length Or Not ir.routine.receiverType Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3084", TBccMessages.GenericMethodImplementationStableRuntimeClassIdentity(ir.specialization.artifact.identity.StableName()))]
			Return ""
		End If
		Local result:TStringBuilder = New TStringBuilder(2048)
		Local genericOwner:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(ir.routine.receiverType, ir)
		If genericOwner Then
			result.Append("struct " + ownerAbi + "_class;~n")
			result.Append("extern struct " + ownerAbi + "_class " + ownerAbi + ";~n")
		Else
			result.Append("struct BBClass_" + TCompilerAbiNamer.Sanitize(ownerAbi) + ";~n")
			result.Append("extern struct BBClass_" + TCompilerAbiNamer.Sanitize(ownerAbi) + " " + ownerAbi + ";~n")
		End If
		For Local dispatcher:TGenericSpecializationNode = EachIn ir.dynamicDispatchers
			Local dispatcherIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(dispatcher, diagnostics)
			If Not dispatcherIr Or Not dispatcherIr.routine Or Not TGenericCDeclarations.DynamicMethodDispatcher(dispatcherIr) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3085", TBccMessages.GenericMethodImplementationRegistrationClosedDispatcherAbi())]
				Continue
			End If
			Local callbackName:String = TGenericCDeclarations.DynamicDispatcherCallbackName(dispatcherIr)
			Local adapterName:String = DynamicImplementationAdapterName(ir, dispatcher)
			Local callbackParameters:String = "BBOBJECT self"
			For Local parameter:TGenericTemplateValueParameter = EachIn dispatcherIr.routine.parameters
				callbackParameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), dispatcherIr, parameter.passingMode)
			Next
			result.Append("typedef " + TGenericCTypes.CFunctionPointerDeclaration(dispatcherIr.routine.returnType, callbackName, callbackParameters, dispatcherIr) + ";~n")
			result.Append("extern void " + TGenericCDeclarations.DynamicDispatcherRegisterName(dispatcherIr) + "(BBClass *owner, " + callbackName + " implementation);~n")
			Local adapterParameters:String = "BBOBJECT self"
			For Local parameter:TGenericTemplateValueParameter = EachIn dispatcherIr.routine.parameters
				adapterParameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), dispatcherIr, parameter.passingMode)
			Next
			result.Append(TGenericCTypes.CFunctionDeclaration(dispatcherIr.routine.returnType, adapterName, adapterParameters, dispatcherIr, "static ") + " {~n    ")
			If TGenericCTypes.CType(dispatcherIr.routine.returnType, dispatcherIr) <> "void" Then result.Append("return ")
			result.Append(ir.routine.abiName + "((" + TGenericCDeclarations.RoutineReceiverCType(ir.routine, ir) + ")self")
			For Local parameter:TGenericTemplateValueParameter = EachIn dispatcherIr.routine.parameters
				result.Append(", " + TCompilerAbiNamer.Sanitize(parameter.name))
			Next
			result.Append(");~n}~n")
		Next
		result.Append("void " + TGenericSpecializationSupport.DynamicImplementationRegistrationName(ir) + "(void) {~n")
		For Local dispatcher:TGenericSpecializationNode = EachIn ir.dynamicDispatchers
			Local dispatcherIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(dispatcher, diagnostics)
			If Not dispatcherIr Or Not dispatcherIr.routine Or Not TGenericCDeclarations.DynamicMethodDispatcher(dispatcherIr) Then Continue
			result.Append("    " + TGenericCDeclarations.DynamicDispatcherRegisterName(dispatcherIr) + "((BBClass *)&" + ownerAbi + ", " + DynamicImplementationAdapterName(ir, dispatcher) + ");~n")
		Next
		result.Append("}~n")
		Return result.ToString()
	End Function

	Function EmitMethodDispatcher:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Or Not ir.routine Or (Not ir.dispatcherImplementations.length And Not ir.routine.body) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3083", TBccMessages.GenericMethodDispatcherConcreteImplementationTarget())]
			Return ""
		End If
		Local result:TStringBuilder = New TStringBuilder(2048)
		Local declaredClasses:TMap = New TMap
		For Local target:TGenericSpecializationNode = EachIn ir.dispatcherImplementations
			Local targetIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(target, diagnostics)
			If Not targetIr Or Not targetIr.routine Or Not targetIr.routine.receiverType Then Continue
			Local ownerAbi:String = RoutineReceiverOwnerAbiName(targetIr)
			If Not ownerAbi.length Or declaredClasses.Contains(ownerAbi.ToLower()) Then Continue
			declaredClasses.Insert(ownerAbi.ToLower(), ownerAbi)
			Local genericOwner:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(targetIr.routine.receiverType, targetIr)
			If genericOwner Then
				result.Append("struct " + ownerAbi + "_class;~n")
				result.Append("extern struct " + ownerAbi + "_class " + ownerAbi + ";~n")
			Else
				result.Append("struct BBClass_" + TCompilerAbiNamer.Sanitize(ownerAbi) + ";~n")
				result.Append("extern struct BBClass_" + TCompilerAbiNamer.Sanitize(ownerAbi) + " " + ownerAbi + ";~n")
			End If
		Next
		result.Append(EmitDynamicDispatcherSupport(ir))
		Local dispatcherParameters:String
		If ir.specialization.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then dispatcherParameters = "BBOBJECT self" Else dispatcherParameters = TGenericCDeclarations.RoutineReceiverCType(ir.routine, ir) + " self"
		For Local parameter:TGenericTemplateValueParameter = EachIn ir.routine.parameters
			dispatcherParameters :+ ", " + TGenericCTypes.CValueDeclaration(parameter.semanticType, TCompilerAbiNamer.Sanitize(parameter.name), ir, parameter.passingMode)
		Next
		result.Append("~n" + TGenericCStatements.EmitGenericGdbLineDirective(ir.routine.source, ir, "") + TGenericCTypes.CFunctionDeclaration(ir.routine.returnType, ir.routine.abiName, dispatcherParameters, ir) + " {~n")
		result.Append("    BBClass *clas;~n")
		result.Append("    struct " + DynamicDispatcherEntryName(ir) + " *dynamic_entry;~n")
		result.Append("    " + TGenericCDeclarations.DynamicDispatcherCallbackName(ir) + " dynamic_implementation;~n")
		result.Append("    if (!self || self == &bbNullObject) { brl_blitz_NullMethodError();")
		If TGenericCTypes.CType(ir.routine.returnType, ir) <> "void" Then result.Append(" return " + TGenericCTypes.DefaultValue(ir.routine.returnType, ir) + ";") Else result.Append(" return;")
		result.Append(" }~n")
		result.Append("    clas = ((BBObject *)self)->clas;~n")
		result.Append("    while (clas) {~n")
		result.Append("        dynamic_implementation = 0;~n")
		result.Append("        BB_LOCK~n")
		result.Append("        dynamic_entry = " + DynamicDispatcherHeadName(ir) + ";~n")
		result.Append("        while (dynamic_entry) {~n")
		result.Append("            if (dynamic_entry->owner == clas) { dynamic_implementation = dynamic_entry->implementation; break; }~n")
		result.Append("            dynamic_entry = dynamic_entry->next;~n")
		result.Append("        }~n")
		result.Append("        BB_UNLOCK~n")
		result.Append("        if (dynamic_implementation) { ")
		If TGenericCTypes.CType(ir.routine.returnType, ir) <> "void" Then result.Append("return ")
		result.Append("dynamic_implementation((BBOBJECT)self")
		For Local parameter:TGenericTemplateValueParameter = EachIn ir.routine.parameters
			result.Append(", " + TCompilerAbiNamer.Sanitize(parameter.name))
		Next
		result.Append(");")
		If TGenericCTypes.CType(ir.routine.returnType, ir) = "void" Then result.Append(" return;")
		result.Append(" }~n")
		For Local target:TGenericSpecializationNode = EachIn ir.dispatcherImplementations
			Local targetIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(target, diagnostics)
			If Not targetIr Or Not targetIr.routine Or Not targetIr.routine.receiverType Then Continue
			Local targetRoutine:TCompilerGenericMethodIr = targetIr.routine
			Local ownerAbi:String = RoutineReceiverOwnerAbiName(targetIr)
			If Not ownerAbi.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3084", TBccMessages.GenericMethodImplementationStableRuntimeClassIdentity(target.artifact.identity.StableName()))]
				Continue
			End If
			result.Append("        if (clas == (BBClass *)&" + ownerAbi + ") { ")
			If TGenericCTypes.CType(ir.routine.returnType, ir) <> "void" Then result.Append("return ")
			result.Append(targetRoutine.abiName + "((struct " + ownerAbi + "_obj *)self")
			For Local parameter:TGenericTemplateValueParameter = EachIn ir.routine.parameters
				result.Append(", " + TCompilerAbiNamer.Sanitize(parameter.name))
			Next
			result.Append(");")
			If TGenericCTypes.CType(ir.routine.returnType, ir) = "void" Then result.Append(" return;")
			result.Append(" }~n")
		Next
		result.Append("        clas = clas->super;~n")
		result.Append("    }~n")
		If ir.routine.body Then
			result.Append(TGenericCStatements.EmitBody(ir.routine.body, ir, ir.routine, diagnostics))
		Else
			result.Append("    brl_blitz_NullMethodError();~n")
			If TGenericCTypes.CType(ir.routine.returnType, ir) <> "void" Then result.Append("    return " + TGenericCTypes.DefaultValue(ir.routine.returnType, ir) + ";~n")
		End If
		result.Append("}~n")
		Return result.ToString()
	End Function

	Function DynamicDispatcherEntryName:String(ir:TCompilerGenericSpecializationIr)
		Return ir.routine.abiName + "_dynamic_entry"
	End Function

	Function DynamicDispatcherHeadName:String(ir:TCompilerGenericSpecializationIr)
		Return ir.routine.abiName + "_dynamic_head"
	End Function

	Function EmitDynamicDispatcherSupport:String(ir:TCompilerGenericSpecializationIr)
		Local entryName:String = DynamicDispatcherEntryName(ir)
		Local headName:String = DynamicDispatcherHeadName(ir)
		Local callbackName:String = TGenericCDeclarations.DynamicDispatcherCallbackName(ir)
		Local registerName:String = TGenericCDeclarations.DynamicDispatcherRegisterName(ir)
		Local result:TStringBuilder = New TStringBuilder(1024)
		result.Append("struct " + entryName + " { BBClass *owner; " + callbackName + " implementation; struct " + entryName + " *next; };~n")
		result.Append("static struct " + entryName + " *" + headName + ";~n")
		result.Append("void " + registerName + "(BBClass *owner, " + callbackName + " implementation) {~n")
		result.Append("    struct " + entryName + " *entry;~n")
		result.Append("    if (!owner || !implementation) return;~n")
		result.Append("    BB_LOCK~n")
		result.Append("    entry = " + headName + ";~n")
		result.Append("    while (entry) {~n")
		result.Append("        if (entry->owner == owner) { entry->implementation = implementation; BB_UNLOCK return; }~n")
		result.Append("        entry = entry->next;~n")
		result.Append("    }~n")
		result.Append("    entry = (struct " + entryName + " *)bbMemAlloc(sizeof(struct " + entryName + "));~n")
		result.Append("    entry->owner = owner;~n")
		result.Append("    entry->implementation = implementation;~n")
		result.Append("    entry->next = " + headName + ";~n")
		result.Append("    " + headName + " = entry;~n")
		result.Append("    BB_UNLOCK~n")
		result.Append("}~n")
		Return result.ToString()
	End Function

	Function RoutineReceiverOwnerAbiName:String(routineIr:TCompilerGenericSpecializationIr)
		If Not routineIr Or Not routineIr.routine Or Not routineIr.routine.receiverType Then Return ""
		If routineIr.routine.receiverType.runtimeAbiName.length Then Return routineIr.routine.receiverType.runtimeAbiName
		Local ownerNode:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(routineIr.routine.receiverType, routineIr)
		If ownerNode Then Return ownerNode.readableAbiName
		Return ""
	End Function

	Function EmitRoutineOwnerDeclaration:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Or Not ir.routine Or Not ir.routine.receiverType Or ir.routine.receiverType.runtimeKind = TEMPLATE_RUNTIME_NONE Then Return ""
		' A quoted application source owns its ordinary Type layout in the sibling
		' generated runtime header already included by UnitPreamble. Re-emitting the
		' same struct here gives every imported generic Method specialization a
		' second C definition of that owner. The primary application source has no
		' definingSourceUnitPath and still needs its local declaration below.
		If ir.specialization And ir.specialization.definingSourceUnitPath.length Then Return ""
		Local artifact:TGenericTemplateArtifact = ir.specialization.artifact
		Local abiName:String = ir.routine.receiverType.runtimeAbiName
		If Not abiName.length Then Return ""
		Local structTag:String = abiName
		If Not ir.routine.receiverIsStruct Then structTag :+ "_obj"
		' The defining module header can supply the ordinary receiver layout.
		' Private Types and embedded class headers still need the fallback.
		Local result:String = "#ifndef " + TCompilerAbiNamer.OrdinaryLayoutMarker(structTag) + "~nstruct " + structTag + " {~n"
		If Not ir.routine.receiverIsStruct Then result :+ "    BBClass *clas;~n"
		For Local ownerField:TGenericTemplateMember = EachIn artifact.containingFields
			Local fieldType:TTemplateTypeReference = TTemplateTypeSubstitution.Apply(ownerField.semanticType, ir.specialization.key.containingTypeArguments, ir.specialization.key.typeArguments)
			Local cFieldType:String = TGenericCTypes.CType(fieldType, ir)
			If Not cFieldType.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericMethodOwnerFieldSupportedCanonicalAbi(ownerField.name))]
				Continue
			End If
			Local fieldLinkageName:String = ownerField.linkageName
			If Not fieldLinkageName.length Then fieldLinkageName = TCompilerAbiNamer.FieldName(abiName, ownerField.name)
			result :+ "    " + TGenericCTypes.CStorageDeclaration(fieldType, fieldLinkageName, ir) + ";~n"
		Next
		Return result + "};~n#endif~n"
	End Function

	Function EmitOrdinaryRuntimeTypeDeclarations:String(node:TGenericTemplateNode, emitted:TMap, diagnostics:TCompilerDiagnostic[] Var, ir:TCompilerGenericSpecializationIr = Null)
		If Not node Then Return ""
		Local result:String = EmitOrdinaryRuntimeTypeDeclaration(node.semanticType, emitted, diagnostics, ir)
		If node.kind = TEMPLATE_NODE_NEW Then result :+ EmitOrdinaryObjectNewDeclaration(node, emitted, diagnostics, ir)
		For Local child:TGenericTemplateNode = EachIn node.children
			result :+ EmitOrdinaryRuntimeTypeDeclarations(child, emitted, diagnostics, ir)
		Next
		Return result
	End Function

	Function EmitOrdinaryRoutineSignatureTypes:String(ir:TCompilerGenericSpecializationIr, emitted:TMap, diagnostics:TCompilerDiagnostic[] Var)
		Local result:String = EmitOrdinaryRuntimeTypeDeclaration(ir.routine.receiverType, emitted, diagnostics, ir)
		result :+ EmitOrdinaryRuntimeTypeDeclaration(ir.routine.returnType, emitted, diagnostics, ir)
		For Local parameter:TGenericTemplateValueParameter = EachIn ir.routine.parameters
			result :+ EmitOrdinaryRuntimeTypeDeclaration(parameter.semanticType, emitted, diagnostics, ir)
		Next
		Return result
	End Function

	Function EmitOrdinaryObjectNewDeclaration:String(node:TGenericTemplateNode, emitted:TMap, diagnostics:TCompilerDiagnostic[] Var, ir:TCompilerGenericSpecializationIr = Null)
		If Not node Or Not node.semanticType Or node.semanticType.runtimeKind <> TEMPLATE_RUNTIME_CLASS Or Not node.semanticType.runtimeAbiName.length Then Return ""
		If Not node.children.length And node.identity <> "ordinary-constructor-signature" Then
			Local zeroArgumentAbiName:String = "_" + node.semanticType.runtimeAbiName + "_New_ObjectNew"
			Local zeroArgumentKey:String = "object-new:" + zeroArgumentAbiName.ToLower()
			If emitted.Contains(zeroArgumentKey) Then Return ""
			emitted.Insert(zeroArgumentKey, node)
			Return "struct " + node.semanticType.runtimeAbiName + "_obj *" + zeroArgumentAbiName + "(void);~n"
		End If
		If Not node.referencedSymbol Then Return ""
		If Not node.referencedSymbol Or Not node.referencedSymbol.overloadKey.length Or TCompilerAbiNamer.Sanitize(node.referencedSymbol.overloadKey) <> node.referencedSymbol.overloadKey Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3062", TBccMessages.GenericParameterizedOrdinaryTypeConstructionStablePublishedAllocationAbi())]
			Return ""
		End If
		Local key:String = "object-new:" + node.referencedSymbol.overloadKey.ToLower()
		If emitted.Contains(key) Then Return ""
		Local signature:TGenericTemplateNode
		If node.identity = "ordinary-constructor-signature" And node.children.length Then signature = node.children[0]
		If Not signature Then Return ""
		Local result:String = "struct " + node.semanticType.runtimeAbiName + "_obj *" + node.referencedSymbol.overloadKey + "("
		If Not TGenericCTypes.EmbeddedTarget(ir) Then result :+ "BBClass *clas"
		For Local index:Int = 0 Until signature.children.length
			Local parameter:TGenericTemplateNode = signature.children[index]
			Local parameterType:String = TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, Int(parameter.valueText))
			If Not parameterType.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3062", TBccMessages.GenericParameterizedOrdinaryTypeConstructorArgumentSupportedValueAbi(index))]
				Return ""
			End If
			If index Or Not TGenericCTypes.EmbeddedTarget(ir) Then result :+ ", "
			result :+ parameterType
		Next
		emitted.Insert(key, node)
		Return result + ");~n"
	End Function

	Function EmitOrdinaryRuntimeTypeDeclarationsForMembers:String(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local emitted:TMap = New TMap
		Local result:String
		For Local runtimeInterface:TTemplateTypeReference = EachIn ir.implementedRuntimeInterfaces
			result :+ EmitOrdinaryRuntimeTypeDeclaration(runtimeInterface, emitted, diagnostics, ir)
		Next
		For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
			result :+ EmitOrdinaryRuntimeSignatureTypeDeclarations(irField.semanticType, ir, emitted, diagnostics)
		Next
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			result :+ EmitOrdinaryRuntimeSignatureTypeDeclarations(staticField.semanticType, ir, emitted, diagnostics)
			result :+ EmitOrdinaryRuntimeTypeDeclarations(staticField.initializer, emitted, diagnostics, ir)
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
				result :+ EmitOrdinaryRuntimeSignatureTypeDeclarations(parameter.semanticType, ir, emitted, diagnostics)
			Next
			result :+ EmitOrdinaryRuntimeTypeDeclarations(constructor.body, emitted, diagnostics, ir)
		Next
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			result :+ EmitOrdinaryRuntimeSignatureTypeDeclarations(irMethod.returnType, ir, emitted, diagnostics)
			result :+ EmitOrdinaryRuntimeSignatureTypeDeclarations(irMethod.receiverType, ir, emitted, diagnostics)
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				result :+ EmitOrdinaryRuntimeSignatureTypeDeclarations(parameter.semanticType, ir, emitted, diagnostics)
			Next
			result :+ EmitOrdinaryRuntimeTypeDeclarations(irMethod.body, emitted, diagnostics, ir)
		Next
		Return result
	End Function

	Function EmitOrdinaryRuntimeSignatureTypeDeclarations:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr, emitted:TMap, diagnostics:TCompilerDiagnostic[] Var)
		If Not value Then Return ""
		Local result:String
		If value.elementType Then result :+ EmitOrdinaryRuntimeSignatureTypeDeclarations(value.elementType, ir, emitted, diagnostics)
		For Local argument:TTemplateTypeReference = EachIn value.arguments
			result :+ EmitOrdinaryRuntimeSignatureTypeDeclarations(argument, ir, emitted, diagnostics)
		Next
		' Canonical generic layouts and descriptors are declared by their owning
		' specialization declarations. Only their ordinary nested arguments need
		' independent file-scope declarations here.
		If TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir) Then Return result
		Return result + EmitOrdinaryRuntimeTypeDeclaration(value, emitted, diagnostics, ir)
	End Function

	Function EmitOrdinaryRuntimeTypeDeclaration:String(value:TTemplateTypeReference, emitted:TMap, diagnostics:TCompilerDiagnostic[] Var, ir:TCompilerGenericSpecializationIr = Null)
		If Not value Then Return ""
		Local result:String
		If value.elementType Then result :+ EmitOrdinaryRuntimeTypeDeclaration(value.elementType, emitted, diagnostics, ir)
		For Local argument:TTemplateTypeReference = EachIn value.arguments
			result :+ EmitOrdinaryRuntimeTypeDeclaration(argument, emitted, diagnostics, ir)
		Next
		If value.runtimeKind = TEMPLATE_RUNTIME_NONE Then Return result
		Local abiName:String = value.runtimeAbiName
		' The runtime header owns Object's descriptor and instance ABI.
		If value.runtimeKind = TEMPLATE_RUNTIME_CLASS And abiName = "bbObjectClass" Then Return result
		' A constructed generic carries its runtime category in artifact format
		' 28, but its concrete declaration is owned by the canonical
		' specialization header rather than an ordinary language-linkage symbol.
		If Not abiName.length And value.arguments.length Then Return result
		If Not abiName.length Or TCompilerAbiNamer.Sanitize(abiName) <> abiName Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3060", TBccMessages.GenericOrdinaryRuntimeIdentityUnsupportedLanguageLinkageName(value.CanonicalName(), abiName))]
			Return result
		End If
		Local key:String = value.runtimeKind + ":" + abiName.ToLower()
		If emitted.Contains(key) Then Return result
		emitted.Insert(key, value)
		Select value.runtimeKind
			Case TEMPLATE_RUNTIME_CLASS
				result :+ "struct " + abiName + "_obj;~n"
				If Not TGenericCTypes.EmbeddedTarget(ir) Then
					result :+ "struct BBClass_" + abiName + ";~n"
					result :+ "extern struct BBClass_" + abiName + " " + abiName + ";~n"
				End If
			Case TEMPLATE_RUNTIME_INTERFACE
				If TGenericCTypes.EmbeddedTarget(ir) Then
					result :+ "static const BMXEmbeddedInterfaceDescriptor " + abiName + "_ifc = { " + TGenericCTypes.CQuoted(value.symbolName) + ", " + TGenericCTypes.CQuoted(abiName) + " };~n"
				Else
					result :+ "extern const struct BBInterface " + abiName + "_ifc;~n"
				End If
			Case TEMPLATE_RUNTIME_STRUCT
				result :+ "struct " + abiName + ";~n"
			Case TEMPLATE_RUNTIME_ENUM
				' Enum values use their retained integral storage ABI, while Enum
				' Arrays also retain the defining Enum's runtime descriptor.
				If Not TGenericCTypes.EmbeddedTarget(ir) Then result :+ "extern BBEnum *" + abiName + "_BBEnum_impl;~n"
			Default
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3060", TBccMessages.GenericOrdinaryRuntimeIdentityUnknownKind(value.CanonicalName(), value.runtimeKind))]
		End Select
		Return result
	End Function

	Function EmitStructComparisons:String(ir:TCompilerGenericSpecializationIr)
		Local members:TCompilerStructComparisonField[]
		For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
			Local member:TCompilerStructComparisonField = New TCompilerStructComparisonField
			member.cName = irField.abiName
			Local fieldType:TTemplateTypeReference = irField.semanticType
			If fieldType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
				member.staticLength = fieldType.staticArrayLength
				fieldType = fieldType.elementType
			End If
			If fieldType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then member.nestedStruct = TGenericCTypes.StructAbiName(fieldType, ir)
			member.isString = TGenericCTypes.StringTemplateType(fieldType)
			If fieldType.kind = TEMPLATE_TYPE_BUILTIN Then
				Select fieldType.symbolName.ToLower()
					Case "float", "double"
						member.isFloat = True
						member.hashFloatBytes = True
					Case "float64", "float128"
						member.isFloat = True
				End Select
			End If
			member.isObject = TGenericCTypes.IsObjectType(fieldType) Or fieldType.runtimeKind = TEMPLATE_RUNTIME_CLASS Or fieldType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE
			member.isPointer = member.isObject Or fieldType.kind = TEMPLATE_TYPE_POINTER Or fieldType.kind = TEMPLATE_TYPE_ARRAY Or fieldType.kind = TEMPLATE_TYPE_CALLABLE Or fieldType.kind = TEMPLATE_TYPE_CLOSURE
			members :+ [member]
		Next
		Local customOrder:String, customEquality:String, customInequality:String, customHash:String
		For Local routine:TCompilerGenericMethodIr = EachIn ir.methods
			If routine.isStatic Or routine.isTypeFunction Or Not routine.returnType Then Continue
			Local returnName:String = routine.returnType.CanonicalName().ToLower()
			If routine.name.ToLower() = "hashcode" And routine.visibility = VISIBILITY_PUBLIC And Not routine.parameters.length And returnName = "uint" Then customHash = routine.abiName
			If routine.parameters.length <> 1 Or returnName <> "int" Then Continue
			If TGenericCTypes.StructAbiName(routine.parameters[0].semanticType, ir) <> ir.specialization.readableAbiName Then Continue
			If routine.name.ToLower() = "compare" And routine.parameters[0].passingMode = PARAMETER_PASS_VAR Then customOrder = routine.abiName
			If routine.name = "=" And routine.visibility = VISIBILITY_PUBLIC And routine.parameters[0].passingMode = PARAMETER_PASS_VALUE Then customEquality = routine.abiName
			If routine.name = "<>" And routine.visibility = VISIBILITY_PUBLIC And routine.parameters[0].passingMode = PARAMETER_PASS_VALUE Then customInequality = routine.abiName
		Next
		Local structTag:String = ir.specialization.readableAbiName
		Return TCompilerStructComparison.Implementation(structTag, members, False, customEquality, TGenericCTypes.EmbeddedTarget(ir)) + ..
			TCompilerStructComparison.Implementation(structTag, members, False, customInequality, TGenericCTypes.EmbeddedTarget(ir), True) + ..
			TCompilerStructComparison.Implementation(structTag, members, True, customOrder, TGenericCTypes.EmbeddedTarget(ir)) + ..
			TCompilerStructComparison.HashImplementation(structTag, members, customEquality.length > 0, customHash, TGenericCTypes.EmbeddedTarget(ir))
	End Function
End Type
