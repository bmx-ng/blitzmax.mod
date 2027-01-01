' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_model.bmx"

Type TCompilerGenericSpecializationLowerer
	Function ReceiverTypeForSpecialization:TTemplateTypeReference(node:TGenericSpecializationNode)
		If Not node Or Not node.artifact Or Not node.artifact.identity Then Return Null
		Local result:TTemplateTypeReference = New TTemplateTypeReference
		result.kind = TEMPLATE_TYPE_NAMED
		result.moduleName = node.artifact.identity.moduleName
		result.symbolName = node.artifact.identity.qualifiedName
		result.arguments = node.key.typeArguments
		result.runtimeAbiName = node.readableAbiName
		Select node.artifact.typeDeclarationKind
			Case GENERIC_TYPE_DECLARATION_STRUCT
				result.runtimeKind = TEMPLATE_RUNTIME_STRUCT
			Case GENERIC_TYPE_DECLARATION_INTERFACE
				result.runtimeKind = TEMPLATE_RUNTIME_INTERFACE
			Default
				result.runtimeKind = TEMPLATE_RUNTIME_CLASS
		End Select
		Return result
	End Function

	Function Lower:TCompilerGenericSpecializationIr(node:TGenericSpecializationNode, diagnostics:String[] Var)
		Local structured:TCompilerDiagnostic[]
		Local result:TCompilerGenericSpecializationIr = Lower(node, structured)
		For Local diagnostic:TCompilerDiagnostic = EachIn structured
			diagnostics :+ [diagnostic.code + " " + diagnostic.message]
		Next
		Return result
	End Function

	Function Lower:TCompilerGenericSpecializationIr(node:TGenericSpecializationNode, diagnostics:TCompilerDiagnostic[] Var)
		If Not node Or Not node.artifact Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3010", TBccMessages.GenericCanonicalSpecializationNodeRequiredLowering())]
			Return Null
		End If
		Local result:TCompilerGenericSpecializationIr = New TCompilerGenericSpecializationIr
		result.specialization = node
		result.isRoutine = node.artifact.identity.declarationKind = GENERIC_DECLARATION_ROUTINE
		result.isInterface = node.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE
		result.isStruct = node.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT
		IndexReferencedSpecializations(result)
		For Local edge:TGenericSpecializationEdge = EachIn node.outgoing
			If edge And edge.target And edge.request And (edge.request.reason = GENERIC_REQUEST_INTERFACE_METHOD_IMPLEMENTATION Or edge.request.reason = GENERIC_REQUEST_ABSTRACT_METHOD_IMPLEMENTATION) Then result.dispatcherImplementations :+ [edge.target]
		Next
		For Local edge:TGenericSpecializationEdge = EachIn node.incoming
			If edge And edge.source And edge.request And (edge.request.reason = GENERIC_REQUEST_INTERFACE_METHOD_IMPLEMENTATION Or edge.request.reason = GENERIC_REQUEST_ABSTRACT_METHOD_IMPLEMENTATION) Then result.dynamicDispatchers :+ [edge.source]
		Next
		node.state = GENERIC_SPECIALIZATION_LOWERING
		If result.isRoutine Then
			LowerRoutine(result, diagnostics)
			BuildClosureEnvironment(result.routine, result, diagnostics)
		Else If result.isInterface Then
			result.inheritedInterfaces = DirectInterfaceParents(node)
			result.inheritedRuntimeInterfaces = DirectRuntimeInterfaceParents(node, result)
			Local expectedParentCount:Int = node.artifact.interfaces.length
			If node.artifact.baseType Then expectedParentCount :+ 1
			If result.inheritedInterfaces.length + DirectRuntimeInterfaceParentCount(node, result) <> expectedParentCount Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericInterfaceInheritanceCanonicalSpecializationGraphTarget())]
				node.state = GENERIC_SPECIALIZATION_FAILED
			End If
			result.methods = EffectiveInterfaceMethods(node, result, diagnostics)
		Else If result.isStruct Then
			If node.artifact.baseType Or node.artifact.interfaces.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3019", TBccMessages.GenericStructSpecializationInheritImplementInterfaces())]
				node.state = GENERIC_SPECIALIZATION_FAILED
			End If
		Else If node.artifact.interfaces.length Then
			Local directInterfaces:TGenericSpecializationNode[] = InterfaceTargets(node)
			result.implementedRuntimeInterfaces = DirectRuntimeInterfaceParents(node, result)
			If directInterfaces.length + DirectRuntimeInterfaceParentCount(node, result) <> node.artifact.interfaces.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericInterfaceImplementationCanonicalSpecializationGraphTarget())]
				node.state = GENERIC_SPECIALIZATION_FAILED
			End If
			result.implementedInterfaces = InterfaceClosure(directInterfaces, diagnostics)
			AppendInheritedRuntimeInterfaces(result, result.implementedInterfaces)
			For Local interfaceNode:TGenericSpecializationNode = EachIn result.implementedInterfaces
				AddReferencedSpecialization(result, interfaceNode)
			Next
		End If
		If Not result.isRoutine And Not result.isInterface And node.artifact.baseType Then
			result.baseSpecialization = InheritanceTarget(node)
			If Not result.baseSpecialization And Not node.ordinaryBase Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3018", TBccMessages.GenericBaseTypeCanonicalSpecializationGraphTarget())]
				node.state = GENERIC_SPECIALIZATION_FAILED
			End If
			If result.baseSpecialization Then
				Local inheritedClassInterfaces:TGenericSpecializationNode[] = ClassInterfaceTargets(result.baseSpecialization)
				result.implementedInterfaces = InterfaceClosure(result.implementedInterfaces + inheritedClassInterfaces, diagnostics)
				AppendInheritedRuntimeInterfaces(result, result.implementedInterfaces)
				For Local interfaceNode:TGenericSpecializationNode = EachIn result.implementedInterfaces
					AddReferencedSpecialization(result, interfaceNode)
				Next
			End If
		End If
		If Not result.isRoutine And Not result.isInterface Then AppendMembers(result, node, New TMap, diagnostics)
		If Not result.isRoutine And Not result.isInterface And Not result.isStruct Then InheritTypeConstructors(result, diagnostics)
		If Not result.isRoutine And Not result.isInterface Then FinalizeMethodAbiNames(result)
		If result.baseSpecialization Then AppendOverriddenRuntimeInterfaces(result)
		If result.isStruct Then
			FinalizeStructConstructors(result, diagnostics)
		Else If Not result.isRoutine And Not result.isInterface And result.constructors.length Then
			FinalizeTypeConstructor(result, diagnostics)
		End If
		If Not result.isRoutine And Not result.isInterface Then
			For Local constructor:TCompilerGenericMethodIr = EachIn result.constructors
				BuildClosureEnvironment(constructor, result, diagnostics)
			Next
			For Local irMethod:TCompilerGenericMethodIr = EachIn result.methods
				BuildClosureEnvironment(irMethod, result, diagnostics)
			Next
		End If
		If Not result.isRoutine And Not result.isInterface Then ValidateInterfaceImplementations(result, diagnostics)
		If node.state <> GENERIC_SPECIALIZATION_FAILED Then node.state = GENERIC_SPECIALIZATION_COMPLETE
		Return result
	End Function

	Function AppendInheritedRuntimeInterfaces(ir:TCompilerGenericSpecializationIr, interfaces:TGenericSpecializationNode[])
		If Not ir Then Return
		For Local interfaceNode:TGenericSpecializationNode = EachIn interfaces
			For Local runtimeInterface:TTemplateTypeReference = EachIn DirectRuntimeInterfaceParents(interfaceNode, ir)
				AppendRuntimeInterface(ir.implementedRuntimeInterfaces, runtimeInterface)
			Next
		Next
	End Function

	Function AppendOverriddenRuntimeInterfaces(ir:TCompilerGenericSpecializationIr)
		Local baseNode:TGenericSpecializationNode = ir.baseSpecialization
		Local seen:TMap = New TMap
		While baseNode And Not seen.Contains(baseNode.key.CanonicalName())
			seen.Insert(baseNode.key.CanonicalName(), baseNode)
			For Local runtimeInterface:TTemplateTypeReference = EachIn DirectRuntimeInterfaceParents(baseNode, ir)
				Local reference:TGenericTemplateInheritanceReference = RuntimeInterfaceReferenceForAbi(ir.specialization, runtimeInterface.runtimeAbiName)
				If Not reference Then Continue
				Local overridesSlot:Int
				For Local slot:TGenericTemplateMember = EachIn reference.runtimeInterfaceSlots
					If Not slot Or Not slot.semanticType Then Continue
					Local requirement:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
					requirement.name = slot.name
					requirement.returnType = slot.semanticType
					requirement.parameters = slot.parameters
					For Local candidate:TCompilerGenericMethodIr = EachIn ir.methods
						If candidate.declaringSpecialization = ir.specialization And ImplementationMatchesRequirement(candidate, requirement, ir) Then overridesSlot = True; Exit
					Next
					If overridesSlot Then Exit
				Next
				If overridesSlot Then AppendRuntimeInterface(ir.implementedRuntimeInterfaces, runtimeInterface)
			Next
			baseNode = InheritanceTarget(baseNode)
		Wend
	End Function

	Function AppendRuntimeInterface(values:TTemplateTypeReference[] Var, candidate:TTemplateTypeReference)
		If Not candidate Or Not candidate.runtimeAbiName.length Then Return
		Local currentValues:TTemplateTypeReference[] = values
		For Local existing:TTemplateTypeReference = EachIn currentValues
			If existing.runtimeAbiName.ToLower() = candidate.runtimeAbiName.ToLower() Then Return
		Next
		values :+ [candidate]
	End Function

	Function RuntimeInterfaceReferenceForAbi:TGenericTemplateInheritanceReference(node:TGenericSpecializationNode, abiName:String, visiting:TMap = Null)
		If Not node Or Not node.artifact Then Return Null
		If Not visiting Then visiting = New TMap
		If visiting.Contains(node.key.CanonicalName()) Then Return Null
		visiting.Insert(node.key.CanonicalName(), node)
		Local baseReference:TGenericTemplateInheritanceReference = RuntimeInterfaceReferenceInTree(node.artifact.baseType, abiName)
		If baseReference Then Return baseReference
		For Local reference:TGenericTemplateInheritanceReference = EachIn node.artifact.interfaces
			Local found:TGenericTemplateInheritanceReference = RuntimeInterfaceReferenceInTree(reference, abiName)
			If found Then Return found
		Next
		For Local parent:TGenericSpecializationNode = EachIn DirectInterfaceParents(node)
			Local found:TGenericTemplateInheritanceReference = RuntimeInterfaceReferenceForAbi(parent, abiName, visiting)
			If found Then Return found
		Next
		Local base:TGenericSpecializationNode = InheritanceTarget(node)
		If base Then Return RuntimeInterfaceReferenceForAbi(base, abiName, visiting)
		Return Null
	End Function

	Function RuntimeInterfaceReferenceInTree:TGenericTemplateInheritanceReference(reference:TGenericTemplateInheritanceReference, abiName:String)
		If Not reference Then Return Null
		If reference.semanticType And reference.semanticType.runtimeAbiName.ToLower() = abiName.ToLower() Then Return reference
		For Local parent:TGenericTemplateInheritanceReference = EachIn reference.runtimeInterfaceParents
			Local found:TGenericTemplateInheritanceReference = RuntimeInterfaceReferenceInTree(parent, abiName)
			If found Then Return found
		Next
		Return Null
	End Function

	Function CollectClosureCaptureNodes(node:TGenericTemplateNode, captures:TGenericTemplateNode[] Var)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL And node.children.length = 3 Then
			Local captureBlock:TGenericTemplateNode = node.children[1]
			If captureBlock And captureBlock.kind = TEMPLATE_NODE_BLOCK And captureBlock.valueText = "closure-literal-captures" Then captures :+ captureBlock.children
			Return
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectClosureCaptureNodes(child, captures)
		Next
	End Function

	Function BuildClosureEnvironment(routine:TCompilerGenericMethodIr, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not routine Or Not routine.body Or routine.closureEnvironment Then Return
		Local captureNodes:TGenericTemplateNode[]
		CollectClosureCaptureNodes(routine.body, captureNodes)
		If Not captureNodes.length Then Return
		Local environment:TCompilerGenericClosureEnvironmentIr = New TCompilerGenericClosureEnvironmentIr
		Local ownerName:String = routine.localRoutineOwnerAbiName
		If Not ownerName.length Then ownerName = routine.abiName
		environment.abiName = TCompilerAbiNamer.Sanitize(ownerName + "_closure_environment")
		environment.localName = "bmx_closure_environment"
		For Local captureNode:TGenericTemplateNode = EachIn captureNodes
			If Not captureNode Or captureNode.kind <> TEMPLATE_NODE_DECLARATION Or (captureNode.identity <> "closure-capture-local" And captureNode.identity <> "closure-capture-parameter" And captureNode.identity <> "closure-capture-self" And captureNode.identity <> "closure-capture-bound-receiver") Or Not captureNode.valueText.length Or Not captureNode.semanticType Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericClosureLiteralInvalidCanonicalCaptureRecord())]
				Continue
			End If
			Local key:String = captureNode.valueText.ToLower()
			Local existing:TCompilerGenericClosureCaptureIr = TCompilerGenericClosureCaptureIr(environment.capturesByName.ValueForKey(key))
			If existing Then
				Local sameDeclaration:Int = existing.isSelf And captureNode.identity = "closure-capture-self"
				If Not sameDeclaration Then sameDeclaration = existing.source And captureNode.source And existing.source.start = captureNode.source.start
				If Not sameDeclaration Or existing.semanticType.CanonicalName() <> captureNode.semanticType.CanonicalName() Or existing.isParameter <> (captureNode.identity = "closure-capture-parameter") Or existing.isSelf <> (captureNode.identity = "closure-capture-self") Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericClosureCaptureAmbiguousAcrossDistinctLexicalDeclarations(captureNode.valueText))]
				Continue
			End If
			' Loop- and Catch-owned cells are planned by the C-unit closure hierarchy,
			' where the environment can be allocated for each executed activation.
			If captureNode.identity <> "closure-capture-bound-receiver" And TGenericSpecializationSupport.InnermostActivationContainingSource(routine.body, captureNode.source) Then Continue
			If captureNode.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Or Not SupportedType(captureNode.semanticType, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericClosureCaptureSupportedManagedEnvironmentAbi(captureNode.valueText))]
				Continue
			End If
			Local capture:TCompilerGenericClosureCaptureIr = New TCompilerGenericClosureCaptureIr
			capture.name = captureNode.valueText
			capture.abiName = TCompilerAbiNamer.Sanitize("capture_" + capture.name + "_" + TCompilerStableDigest.Sha256(key + ":" + captureNode.semanticType.CanonicalName())[..12])
			capture.semanticType = captureNode.semanticType
			capture.isParameter = captureNode.identity = "closure-capture-parameter"
			capture.isSelf = captureNode.identity = "closure-capture-self"
			capture.isBoundReceiver = captureNode.identity = "closure-capture-bound-receiver"
			capture.source = captureNode.source
			environment.captures :+ [capture]
			environment.capturesByName.Insert(key, capture)
		Next
		If environment.captures.length Then routine.closureEnvironment = environment
	End Function

	Function FinalizeMethodAbiNames(ir:TCompilerGenericSpecializationIr)
		If Not ir Then Return
		Local overloadCounts:TMap = New TMap
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If Not irMethod Or Not irMethod.declaringSpecialization Then Continue
			Local baseName:String = TCompilerAbiNamer.Sanitize(irMethod.declaringSpecialization.readableAbiName + "_" + irMethod.name)
			Local key:String = baseName.ToLower()
			Local count:Int = Int(String(overloadCounts.ValueForKey(key)))
			overloadCounts.Insert(key, String(count + 1))
		Next
		For Local irMethod:TCompilerGenericMethodIr = EachIn ir.methods
			If Not irMethod Or Not irMethod.declaringSpecialization Then Continue
			Local baseName:String = TCompilerAbiNamer.Sanitize(irMethod.declaringSpecialization.readableAbiName + "_" + irMethod.name)
			Local count:Int = Int(String(overloadCounts.ValueForKey(baseName.ToLower())))
			irMethod.abiName = baseName
			If count > 1 Then irMethod.abiName = irMethod.abiName + "__" + TCompilerStableDigest.Sha256(irMethod.signatureKey)[..12]
		Next
	End Function

	Function LowerRoutine(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Or Not ir.specialization Or ir.specialization.artifact.members.length <> 1 Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3010", TBccMessages.GenericCanonicalGenericRoutineArtifactContainExactlyRoutineRecord())]
			If ir And ir.specialization Then ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
			Return
		End If
		Local member:TGenericTemplateMember = ir.specialization.artifact.members[0]
		If member.kind <> TEMPLATE_MEMBER_METHOD Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3010", TBccMessages.GenericCanonicalGenericRoutineArtifactContainsInvalidMemberRecord())]
			ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
			Return
		End If
		Local routine:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
		routine.name = member.name
		routine.visibility = member.visibility
		routine.metadata = member.metadata
		routine.abiName = ir.specialization.readableAbiName
		routine.receiverType = TTemplateTypeSubstitution.Apply(ir.specialization.artifact.containingType, ir.specialization.key.containingTypeArguments, ir.specialization.key.typeArguments)
		routine.receiverIsStruct = ir.specialization.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT
		routine.returnType = TTemplateTypeSubstitution.Apply(member.semanticType, ir.specialization.key.containingTypeArguments, ir.specialization.key.typeArguments)
		routine.parameters = SubstituteRoutineParameters(member.parameters, ir.specialization.key.containingTypeArguments, ir.specialization.key.typeArguments)
		routine.body = SubstituteRoutineNode(member.body, ir.specialization.key.containingTypeArguments, ir.specialization.key.typeArguments)
		routine.source = member.source
		routine.declaringSpecialization = ir.specialization
		If ir.specialization.artifact.isMethod And Not SupportedType(routine.receiverType, ir) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3016", TBccMessages.GenericMethodUnsupportedContainingTypeReceiverAbi(member.name))]
			ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
		End If
		If Not SupportedType(routine.returnType, ir) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3012", TBccMessages.GenericRoutineSpecializesUnsupportedReturnType(member.name, routine.returnType.CanonicalName()))]
			ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
		End If
		For Local parameter:TGenericTemplateValueParameter = EachIn routine.parameters
			If Not SupportedCallableParameter(parameter, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3016", TBccMessages.GenericRoutineParametersSpecializeSupportedValueAbiTypesSupportedVar(member.name, parameter.name))]
				ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
			End If
		Next
		ir.routine = routine
	End Function

	Function SubstituteRoutineParameters:TGenericTemplateValueParameter[](parameters:TGenericTemplateValueParameter[], containingArguments:TTemplateTypeReference[], arguments:TTemplateTypeReference[])
		Local result:TGenericTemplateValueParameter[] = New TGenericTemplateValueParameter[parameters.length]
		For Local index:Int = 0 Until parameters.length
			Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
			parameter.name = parameters[index].name
			parameter.ordinal = parameters[index].ordinal
			parameter.semanticType = TTemplateTypeSubstitution.Apply(parameters[index].semanticType, containingArguments, arguments)
			parameter.passingMode = parameters[index].passingMode
			parameter.optional = parameters[index].optional
			parameter.defaultValue = SubstituteRoutineNode(parameters[index].defaultValue, containingArguments, arguments)
			parameter.source = parameters[index].source
			result[index] = parameter
		Next
		Return result
	End Function

	Function SubstituteRoutineNode:TGenericTemplateNode(node:TGenericTemplateNode, containingArguments:TTemplateTypeReference[], arguments:TTemplateTypeReference[])
		If Not node Then Return Null
		Local result:TGenericTemplateNode = New TGenericTemplateNode
		result.kind = node.kind
		result.identity = node.identity
		result.semanticType = TTemplateTypeSubstitution.Apply(node.semanticType, containingArguments, arguments)
		result.referencedSymbol = node.referencedSymbol
		result.source = node.source
		result.valueText = node.valueText
		result.runtimeDispatchKind = node.runtimeDispatchKind
		result.runtimeDispatchIndex = node.runtimeDispatchIndex
		result.children = New TGenericTemplateNode[node.children.length]
		For Local index:Int = 0 Until node.children.length
			result.children[index] = SubstituteRoutineNode(node.children[index], containingArguments, arguments)
		Next
		If result.kind = TEMPLATE_NODE_CALL And result.children.length And result.children[0] And result.children[0].kind = TEMPLATE_NODE_BLOCK And result.children[0].valueText = "deferred-routine-candidates" Then
			ResolveDeferredRoutineCall(result)
		End If
		Return result
	End Function

	Function ResolveDeferredRoutineCall(call:TGenericTemplateNode)
		If Not call Or Not call.children.length Then Return
		Local candidates:TGenericTemplateNode = call.children[0]
		Local selected:TGenericTemplateNode
		Local selectedCost:Int
		Local ambiguous:Int
		For Local candidate:TGenericTemplateNode = EachIn candidates.children
			If Not candidate Then Continue
			Local receiverOffset:Int = 0
			If candidate.kind = TEMPLATE_NODE_CALL Then receiverOffset = 1
			If candidate.children.length - receiverOffset <> call.children.length - 1 Then Continue
			Local matches:Int = True
			Local cost:Int
			If Not receiverOffset And candidates.identity = "member-scope" Then cost = 1000000
			For Local index:Int = receiverOffset Until candidate.children.length
				Local parameter:TGenericTemplateNode = candidate.children[index]
				Local argument:TGenericTemplateNode = call.children[index - receiverOffset + 1]
				Local conversionCost:Int = DeferredRoutineConversionCost(parameter, argument)
				If conversionCost < 0 Then
					matches = False
					Exit
				End If
				cost :+ conversionCost
			Next
			If Not matches Then Continue
			If Not selected Or cost < selectedCost Then
				selected = candidate
				selectedCost = cost
				ambiguous = False
			Else If cost = selectedCost Then
				ambiguous = True
			End If
		Next
		If Not selected Or ambiguous Then
			If Not ambiguous And (call.children.length = 2 Or call.children.length = 3) And call.children[1] And call.children[1].semanticType Then
				Local operandType:TTemplateTypeReference = call.children[1].semanticType
				Local matchingOperands:Int = call.children.length = 2
				If Not matchingOperands And call.children[2] And call.children[2].semanticType Then matchingOperands = operandType.CanonicalName() = call.children[2].semanticType.CanonicalName()
				If operandType.runtimeKind = TEMPLATE_RUNTIME_STRUCT And matchingOperands Then
					For Local candidate:TGenericTemplateNode = EachIn candidates.children
						If Not candidate.referencedSymbol Then Continue
						Local linkage:String = candidate.referencedSymbol.overloadKey.ToLower()
						Local operation:String
						If call.children.length = 2 And linkage.StartsWith("brl_blitz_defaultcomparator_hashcode_") Then operation = "struct-hash"
						If call.children.length = 3 And linkage.StartsWith("brl_blitz_defaultcomparator_compare_") Then operation = "struct-compare"
						If call.children.length = 3 And linkage.StartsWith("brl_blitz_defaultcomparator_equals_") Then operation = "="
						If Not operation.length Then Continue
						call.kind = TEMPLATE_NODE_OPERATOR
						call.valueText = operation
						call.children = call.children[1..]
						Return
					Next
				End If
			End If
			call.valueText = "unresolved-deferred-overload"
			For Local index:Int = 1 Until call.children.length
				If call.children[index] And call.children[index].semanticType Then call.valueText = call.valueText + ":" + call.children[index].semanticType.CanonicalName()
			Next
			Return
		End If
		call.referencedSymbol = selected.referencedSymbol
		call.semanticType = selected.semanticType
		call.valueText = selected.referencedSymbol.qualifiedName
		If selected.kind = TEMPLATE_NODE_CALL Then
			call.runtimeDispatchKind = selected.runtimeDispatchKind
			call.runtimeDispatchIndex = selected.runtimeDispatchIndex
			call.identity = selected.identity
			call.children[0] = selected.children[0]
			call.valueText = call.valueText[call.valueText.FindLast(".") + 1..]
			For Local index:Int = 1 Until call.children.length
				Local targetType:TTemplateTypeReference = selected.children[index].semanticType
				Local argument:TGenericTemplateNode = call.children[index]
				If targetType.CanonicalName() = argument.semanticType.CanonicalName() Then Continue
				Local conversion:TGenericTemplateNode = New TGenericTemplateNode
				conversion.kind = TEMPLATE_NODE_CONVERSION
				conversion.semanticType = targetType
				conversion.source = argument.source
				conversion.children = [argument]
				call.children[index] = conversion
			Next
		Else
			Local signature:TGenericTemplateNode = New TGenericTemplateNode
			signature.kind = TEMPLATE_NODE_BLOCK
			signature.valueText = "ordinary-routine-signature"
			signature.source = selected.source
			signature.children = selected.children
			call.children[0] = signature
		End If
	End Function

	Function DeferredRoutineConversionCost:Int(parameter:TGenericTemplateNode, argument:TGenericTemplateNode)
		If Not parameter Or Not argument Or Not parameter.semanticType Or Not argument.semanticType Then Return -1
		If parameter.semanticType.CanonicalName() = argument.semanticType.CanonicalName() Then Return 0
		If argument.semanticType.kind = TEMPLATE_TYPE_NAMED And argument.semanticType.runtimeKind = TEMPLATE_RUNTIME_ENUM And parameter.semanticType.kind = TEMPLATE_TYPE_BUILTIN Then
			If parameter.semanticType.symbolName.ToLower() = argument.semanticType.runtimeValueType.ToLower() Then Return 1
		End If
		If parameter.semanticType.kind <> TEMPLATE_TYPE_BUILTIN Or parameter.semanticType.symbolName.ToLower() <> "object" Then Return -1
		If argument.semanticType.kind = TEMPLATE_TYPE_ARRAY Then Return 1
		If argument.semanticType.kind = TEMPLATE_TYPE_BUILTIN Then
			Local builtinName:String = argument.semanticType.symbolName.ToLower()
			If builtinName = "string" Or builtinName = "object" Then Return 1
			Return -1
		End If
		If argument.semanticType.kind = TEMPLATE_TYPE_NAMED And (argument.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS Or argument.semanticType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE) Then Return 1
		Return -1
	End Function

	Function InterfaceTargets:TGenericSpecializationNode[](node:TGenericSpecializationNode)
		Local result:TGenericSpecializationNode[] = New TGenericSpecializationNode[0]
		For Local edge:TGenericSpecializationEdge = EachIn node.outgoing
			If edge And edge.request And edge.request.reason = GENERIC_REQUEST_INTERFACE And edge.target Then result :+ [edge.target]
		Next
		Return result
	End Function

	Function ClassInterfaceTargets:TGenericSpecializationNode[](node:TGenericSpecializationNode, visiting:TMap = Null)
		If Not node Then Return New TGenericSpecializationNode[0]
		If Not visiting Then visiting = New TMap
		If visiting.Contains(node.key.CanonicalName()) Then Return New TGenericSpecializationNode[0]
		visiting.Insert(node.key.CanonicalName(), node)
		Local result:TGenericSpecializationNode[] = InterfaceTargets(node)
		Local baseNode:TGenericSpecializationNode = InheritanceTarget(node)
		If baseNode And baseNode.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_INTERFACE Then
			result :+ ClassInterfaceTargets(baseNode, visiting)
		End If
		visiting.Remove(node.key.CanonicalName())
		Return result
	End Function

	Function DirectInterfaceParents:TGenericSpecializationNode[](node:TGenericSpecializationNode)
		Local result:TGenericSpecializationNode[] = New TGenericSpecializationNode[0]
		Local primary:TGenericSpecializationNode = InheritanceTarget(node)
		If primary And primary.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then result :+ [primary]
		For Local target:TGenericSpecializationNode = EachIn InterfaceTargets(node)
			If target And target.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then result :+ [target]
		Next
		Return result
	End Function

	Function DirectRuntimeInterfaceParents:TTemplateTypeReference[](node:TGenericSpecializationNode, ir:TCompilerGenericSpecializationIr)
		Local result:TTemplateTypeReference[] = New TTemplateTypeReference[0]
		If Not node Or Not node.artifact Then Return result
		If node.artifact.baseType Then AppendRuntimeInterfaceParentReference(node.artifact.baseType, node, ir, result)
		For Local parent:TGenericTemplateInheritanceReference = EachIn node.artifact.interfaces
			AppendRuntimeInterfaceParentReference(parent, node, ir, result)
		Next
		Return result
	End Function

	Function DirectRuntimeInterfaceParentCount:Int(node:TGenericSpecializationNode, ir:TCompilerGenericSpecializationIr)
		Local result:Int
		If Not node Or Not node.artifact Then Return result
		If node.artifact.baseType Then
			Local baseType:TTemplateTypeReference = node.artifact.baseType.semanticType
			If baseType And baseType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE And baseType.runtimeAbiName.length And Not ReferencedSpecialization(baseType, ir) Then result :+ 1
		End If
		For Local reference:TGenericTemplateInheritanceReference = EachIn node.artifact.interfaces
			If Not reference Or Not reference.semanticType Then Continue
			Local interfaceType:TTemplateTypeReference = reference.semanticType
			If interfaceType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE And interfaceType.runtimeAbiName.length And Not ReferencedSpecialization(interfaceType, ir) Then result :+ 1
		Next
		Return result
	End Function

	Function AppendRuntimeInterfaceParentReference(reference:TGenericTemplateInheritanceReference, node:TGenericSpecializationNode, ir:TCompilerGenericSpecializationIr, result:TTemplateTypeReference[] Var)
		If Not reference Then Return
		AppendRuntimeInterfaceParent(reference.semanticType, node, ir, result)
		For Local parent:TGenericTemplateInheritanceReference = EachIn reference.runtimeInterfaceParents
			AppendRuntimeInterfaceParentReference(parent, node, ir, result)
		Next
	End Function

	Function AppendRuntimeInterfaceParent(value:TTemplateTypeReference, node:TGenericSpecializationNode, ir:TCompilerGenericSpecializationIr, result:TTemplateTypeReference[] Var)
		If Not value Or Not node Then Return
		Local closed:TTemplateTypeReference = TTemplateTypeSubstitution.Apply(value, node.key.containingTypeArguments, node.key.typeArguments)
		If Not closed Or closed.runtimeKind <> TEMPLATE_RUNTIME_INTERFACE Or Not closed.runtimeAbiName.length Then Return
		If ReferencedSpecialization(closed, ir) Then Return
		Local currentResult:TTemplateTypeReference[] = result
		For Local existing:TTemplateTypeReference = EachIn currentResult
			If existing.runtimeAbiName.ToLower() = closed.runtimeAbiName.ToLower() Then Return
		Next
		result :+ [closed]
	End Function

	Function InterfaceClosure:TGenericSpecializationNode[](directInterfaces:TGenericSpecializationNode[], diagnostics:TCompilerDiagnostic[] Var)
		Local result:TGenericSpecializationNode[] = New TGenericSpecializationNode[0]
		Local seen:TMap = New TMap
		Local visiting:TMap = New TMap
		For Local interfaceNode:TGenericSpecializationNode = EachIn directInterfaces
			AppendInterfaceClosure(interfaceNode, result, seen, visiting, diagnostics)
		Next
		Return result
	End Function

	Function AppendInterfaceClosure(node:TGenericSpecializationNode, result:TGenericSpecializationNode[] Var, seen:TMap, visiting:TMap, diagnostics:TCompilerDiagnostic[] Var)
		If Not node Then Return
		If seen.Contains(node.key.CanonicalName()) Then Return
		If visiting.Contains(node.key.CanonicalName()) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericRecursiveGenericInterfaceInheritanceReachedSpecialization(node.key.CanonicalName()))]
			Return
		End If
		visiting.Insert(node.key.CanonicalName(), node)
		For Local parent:TGenericSpecializationNode = EachIn DirectInterfaceParents(node)
			AppendInterfaceClosure(parent, result, seen, visiting, diagnostics)
		Next
		visiting.Remove(node.key.CanonicalName())
		If Not seen.Contains(node.key.CanonicalName()) Then
			seen.Insert(node.key.CanonicalName(), node)
			result :+ [node]
		End If
	End Function

	Function EffectiveInterfaceMethods:TCompilerGenericMethodIr[](node:TGenericSpecializationNode, ownerIr:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local result:TCompilerGenericMethodIr[] = New TCompilerGenericMethodIr[0]
		Local seen:TMap = New TMap
		Local visiting:TMap = New TMap
		AppendEffectiveInterfaceMethods(node, ownerIr, result, seen, visiting, diagnostics)
		Return result
	End Function

	Function AppendEffectiveInterfaceMethods(node:TGenericSpecializationNode, ownerIr:TCompilerGenericSpecializationIr, result:TCompilerGenericMethodIr[] Var, seen:TMap, visiting:TMap, diagnostics:TCompilerDiagnostic[] Var)
		If Not node Then Return
		If seen.Contains(node.key.CanonicalName()) Then Return
		If visiting.Contains(node.key.CanonicalName()) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericRecursiveGenericInterfaceMethodLayoutReachedSpecialization(node.key.CanonicalName()))]
			If ownerIr And ownerIr.specialization Then ownerIr.specialization.state = GENERIC_SPECIALIZATION_FAILED
			Return
		End If
		visiting.Insert(node.key.CanonicalName(), node)
		For Local parent:TGenericSpecializationNode = EachIn DirectInterfaceParents(node)
			AppendEffectiveInterfaceMethods(parent, ownerIr, result, seen, visiting, diagnostics)
		Next
		For Local member:TGenericTemplateMember = EachIn node.artifact.members
			If member.kind <> TEMPLATE_MEMBER_METHOD Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericInterfaceMemberNotMethod(member.name))]
				If ownerIr And ownerIr.specialization Then ownerIr.specialization.state = GENERIC_SPECIALIZATION_FAILED
				Continue
			End If
			Local irMethod:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
			irMethod.name = member.name
			irMethod.visibility = member.visibility
			irMethod.metadata = member.metadata
			irMethod.abiName = TCompilerAbiNamer.Sanitize(node.readableAbiName + "_" + member.name)
			irMethod.returnType = TTemplateTypeSubstitution.Apply(member.semanticType, node.key.typeArguments)
			irMethod.receiverType = ReceiverTypeForSpecialization(node)
			irMethod.receiverIsStruct = node.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT
			irMethod.parameters = SubstituteParameters(member.parameters, node.key.typeArguments)
			irMethod.signatureKey = MethodSignatureKey(irMethod)
			irMethod.body = SubstituteNode(member.body, node.key.typeArguments)
			irMethod.interfaceMethodKind = member.interfaceMethodKind
			irMethod.source = member.source
			irMethod.declaringSpecialization = node
			If Not SupportedType(irMethod.returnType, ownerIr) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3012", TBccMessages.GenericInterfaceMethodSpecializesUnsupportedReturnType(member.name, irMethod.returnType.CanonicalName()))]
				If ownerIr And ownerIr.specialization Then ownerIr.specialization.state = GENERIC_SPECIALIZATION_FAILED
				Continue
			End If
			Local supportedParameters:Int = True
			For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
				If Not SupportedParameterType(parameter.semanticType, ownerIr) Then supportedParameters = False
			Next
			If Not supportedParameters Then Continue
			Local selectorIndex:Int = -1
			For Local index:Int = 0 Until result.length
				If MethodSelectorsMatch(result[index], irMethod) Then selectorIndex = index; Exit
			Next
			If selectorIndex >= 0 Then
				Local inheritedMethod:TCompilerGenericMethodIr = result[selectorIndex]
				If irMethod.returnType.CanonicalName() = inheritedMethod.returnType.CanonicalName() Then
					' An explicit declaration on the derived Interface owns the
					' inherited selector without changing its stable slot.
					If ownerIr And node = ownerIr.specialization And inheritedMethod.declaringSpecialization <> node Then
						irMethod.slotName = inheritedMethod.slotName
						result[selectorIndex] = irMethod
					End If
					Continue
				End If
				If InterfaceReturnConforms(irMethod.returnType, inheritedMethod.returnType, ownerIr) Then
					' Parent order is semantically observable when the inherited
					' receiver binds the wider return. Only an explicit declaration
					' on this Interface refines ownership and the closed result.
					If ownerIr And node = ownerIr.specialization Then
						irMethod.slotName = inheritedMethod.slotName
						result[selectorIndex] = irMethod
					End If
					Continue
				End If
				If InterfaceReturnConforms(inheritedMethod.returnType, irMethod.returnType, ownerIr) Then Continue
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3081", TBccMessages.GenericInheritedGenericInterfaceSelectorIncompatibleReturnTypes(irMethod.name, inheritedMethod.returnType.CanonicalName(), irMethod.returnType.CanonicalName()))]
				If ownerIr And ownerIr.specialization Then ownerIr.specialization.state = GENERIC_SPECIALIZATION_FAILED
				Continue
			End If
			irMethod.slotName = TCompilerAbiNamer.Sanitize("m_" + member.name.ToLower() + "_" + result.length)
			result :+ [irMethod]
		Next
		visiting.Remove(node.key.CanonicalName())
		seen.Insert(node.key.CanonicalName(), node)
	End Function

	Function ValidateInterfaceImplementations(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		For Local interfaceNode:TGenericSpecializationNode = EachIn ir.implementedInterfaces
			Local requirements:TCompilerGenericMethodIr[] = EffectiveInterfaceMethods(interfaceNode, ir, diagnostics)
			For Local requirement:TCompilerGenericMethodIr = EachIn requirements
				Local found:Int = requirement.interfaceMethodKind = TEMPLATE_INTERFACE_METHOD_DEFAULT
				For Local implementation:TCompilerGenericMethodIr = EachIn ir.methods
					If ImplementationMatchesRequirement(implementation, requirement, ir) Then found = True; Exit
				Next
				If Not found Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericTypeNotImplementInterfaceMethod(ir.specialization.artifact.identity.qualifiedName, requirement.name))]
					ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
				End If
			Next
		Next
		For Local runtimeInterface:TTemplateTypeReference = EachIn ir.implementedRuntimeInterfaces
			Local reference:TGenericTemplateInheritanceReference = RuntimeInterfaceReferenceForAbi(ir.specialization, runtimeInterface.runtimeAbiName)
			If Not reference Or (Not reference.runtimeInterfaceLayoutPublished And runtimeInterface.runtimeAbiName.ToLower() <> "brl_blitz_icloseable") Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericOrdinaryInterfacePublishedSlotLayout(runtimeInterface.runtimeAbiName))]
				ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
				Continue
			End If
			For Local slot:TGenericTemplateMember = EachIn reference.runtimeInterfaceSlots
				If Not slot Or slot.kind <> TEMPLATE_MEMBER_METHOD Or Not slot.semanticType Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericOrdinaryInterfaceInvalidPublishedSlot(runtimeInterface.runtimeAbiName))]
					ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
					Continue
				End If
				Local requirement:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
				requirement.name = slot.name
				requirement.returnType = slot.semanticType
				requirement.parameters = slot.parameters
				Local found:Int = slot.interfaceMethodKind = TEMPLATE_INTERFACE_METHOD_DEFAULT And slot.linkageName.length > 0
				For Local implementation:TCompilerGenericMethodIr = EachIn ir.methods
					If ImplementationMatchesRequirement(implementation, requirement, ir) Then found = True; Exit
				Next
				If Not found Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3017", TBccMessages.GenericTypeNotImplementOrdinaryInterfaceMethod(ir.specialization.artifact.identity.qualifiedName, slot.name))]
					ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
				End If
			Next
		Next
	End Function

	Function MethodSignaturesMatch:Int(implementation:TCompilerGenericMethodIr, requirement:TCompilerGenericMethodIr)
		If Not implementation Then Return False
		If Not requirement Then Return False
		If Not MethodSelectorsMatch(implementation, requirement) Then Return False
		Return implementation.returnType.CanonicalName() = requirement.returnType.CanonicalName()
	End Function

	Function MethodSelectorsMatch:Int(implementation:TCompilerGenericMethodIr, requirement:TCompilerGenericMethodIr)
		If Not implementation Then Return False
		If Not requirement Then Return False
		If implementation.name.ToLower() <> requirement.name.ToLower() Then Return False
		If implementation.parameters.length <> requirement.parameters.length Then Return False
		For Local index:Int = 0 Until implementation.parameters.length
			If implementation.parameters[index].passingMode <> requirement.parameters[index].passingMode Then Return False
			If implementation.parameters[index].semanticType.CanonicalName() <> requirement.parameters[index].semanticType.CanonicalName() Then Return False
		Next
		Return True
	End Function

	Function InterfaceReturnConforms:Int(candidate:TTemplateTypeReference, requirement:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not candidate Or Not requirement Then Return False
		If candidate.CanonicalName() = requirement.CanonicalName() Then Return True
		If requirement.kind = TEMPLATE_TYPE_BUILTIN And requirement.symbolName.ToLower() = "object" Then
			If candidate.kind = TEMPLATE_TYPE_ARRAY Then Return True
			If candidate.kind = TEMPLATE_TYPE_BUILTIN And candidate.symbolName.ToLower() = "string" Then Return True
			If candidate.kind = TEMPLATE_TYPE_NAMED And (candidate.runtimeKind = TEMPLATE_RUNTIME_CLASS Or candidate.runtimeKind = TEMPLATE_RUNTIME_INTERFACE) Then Return True
			Local managedCandidate:TGenericSpecializationNode = ReferencedSpecialization(candidate, ir)
			If managedCandidate And managedCandidate.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT Then Return True
		End If
		Local candidateSpecialization:TGenericSpecializationNode = ReferencedSpecialization(candidate, ir)
		Local requirementSpecialization:TGenericSpecializationNode = ReferencedSpecialization(requirement, ir)
		If Not candidateSpecialization Or Not requirementSpecialization Then Return False
		Return SpecializationConformsTo(candidateSpecialization, requirementSpecialization, New TMap)
	End Function

	Function ImplementationMatchesRequirement:Int(implementation:TCompilerGenericMethodIr, requirement:TCompilerGenericMethodIr, ir:TCompilerGenericSpecializationIr)
		If Not implementation Or Not requirement Then Return False
		If implementation.name.ToLower() <> requirement.name.ToLower() Or implementation.parameters.length <> requirement.parameters.length Then Return False
		For Local index:Int = 0 Until implementation.parameters.length
			If implementation.parameters[index].passingMode <> requirement.parameters[index].passingMode Then Return False
			If implementation.parameters[index].semanticType.CanonicalName() <> requirement.parameters[index].semanticType.CanonicalName() Then Return False
		Next
		Return InterfaceReturnConforms(implementation.returnType, requirement.returnType, ir)
	End Function

	Function SpecializationConformsTo:Int(candidate:TGenericSpecializationNode, requirement:TGenericSpecializationNode, visiting:TMap)
		If Not candidate Or Not requirement Then Return False
		If candidate.key.CanonicalName() = requirement.key.CanonicalName() Then Return True
		If visiting.Contains(candidate.key.CanonicalName()) Then Return False
		visiting.Insert(candidate.key.CanonicalName(), candidate)
		For Local edge:TGenericSpecializationEdge = EachIn candidate.outgoing
			If Not edge Or Not edge.target Or Not edge.request Then Continue
			If edge.request.reason <> GENERIC_REQUEST_INTERFACE And edge.request.reason <> GENERIC_REQUEST_INHERITANCE Then Continue
			If SpecializationConformsTo(edge.target, requirement, visiting) Then
				visiting.Remove(candidate.key.CanonicalName())
				Return True
			End If
		Next
		visiting.Remove(candidate.key.CanonicalName())
		Return False
	End Function

	Function InheritanceTarget:TGenericSpecializationNode(node:TGenericSpecializationNode)
		For Local edge:TGenericSpecializationEdge = EachIn node.outgoing
			If edge And edge.request And edge.request.reason = GENERIC_REQUEST_INHERITANCE Then Return edge.target
		Next
		Return Null
	End Function

	Function AppendMembers(ir:TCompilerGenericSpecializationIr, memberNode:TGenericSpecializationNode, inheritancePath:TMap, diagnostics:TCompilerDiagnostic[] Var)
		If inheritancePath.Contains(memberNode.key.CanonicalName()) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3018", TBccMessages.GenericRecursiveGenericBaseLayoutReachedSpecialization(memberNode.key.CanonicalName()))]
			ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
			Return
		End If
		inheritancePath.Insert(memberNode.key.CanonicalName(), memberNode)
		Local inheritedBase:TGenericSpecializationNode = InheritanceTarget(memberNode)
		If inheritedBase Then AppendMembers(ir, inheritedBase, inheritancePath, diagnostics)
		If memberNode.ordinaryBase Then
			ir.ordinaryBase = memberNode.ordinaryBase
			ir.fields :+ ir.ordinaryBase.fields
			ir.methods :+ ir.ordinaryBase.methods
		End If
		For Local memberEdge:TGenericSpecializationEdge = EachIn memberNode.outgoing
			If memberEdge And memberEdge.target Then AddReferencedSpecialization(ir, memberEdge.target)
		Next
		Local fieldStart:Int = ir.fields.length
		For Local member:TGenericTemplateMember = EachIn memberNode.artifact.members
			Select member.kind
				Case TEMPLATE_MEMBER_FIELD
					Local existingFields:TCompilerGenericFieldIr[] = ir.fields
					If member.isStatic Then existingFields = ir.staticFields
					For Local existingField:TCompilerGenericFieldIr = EachIn existingFields
						If existingField.declaringSpecialization = memberNode And existingField.name.ToLower() = member.name.ToLower() Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3018", TBccMessages.GenericDuplicateGenericMemberSpecialization(member.name, memberNode.key.CanonicalName()))]
							ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
							Exit
						End If
					Next
					If ir.specialization.state = GENERIC_SPECIALIZATION_FAILED Then Continue
					Local irField:TCompilerGenericFieldIr = New TCompilerGenericFieldIr
					irField.name = member.name
					If member.isStatic Then
						irField.abiName = StaticFieldAbiName(memberNode, member.name)
					Else
						irField.abiName = TCompilerAbiNamer.Sanitize("_" + memberNode.readableAbiName.ToLower() + "_" + member.name.ToLower())
					End If
					irField.visibility = member.visibility
					irField.isReadOnly = member.isReadOnly
					irField.metadata = member.metadata
					irField.isThreadedGlobal = member.identity.StartsWith("threaded-static:")
					irField.semanticType = TTemplateTypeSubstitution.Apply(member.semanticType, memberNode.key.typeArguments)
					irField.initializer = SubstituteNode(member.body, memberNode.key.typeArguments)
					irField.source = member.source
					irField.declaringSpecialization = memberNode
					If (Not SupportedType(irField.semanticType, ir) And Not SupportedStaticArrayType(irField.semanticType, ir)) Or (ir.isStruct And Not SupportedStructType(irField.semanticType, False, ir)) Then
						If ir.isStruct Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3011", TBccMessages.GenericStructFieldSupportedClosedValueAbi(member.name, irField.semanticType.CanonicalName()))]
						Else
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3011", TBccMessages.GenericFieldSpecializesUnsupportedType(member.name, irField.semanticType.CanonicalName()))]
						End If
						ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
					Else
						Local nestedStruct:TGenericSpecializationNode = ReferencedSpecialization(irField.semanticType, ir)
						If ir.isStruct And nestedStruct And Not HasZeroArgumentStructConstruction(nestedStruct.artifact) Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3015", TBccMessages.GenericStructFieldRequiresZeroArgumentConstructionPathNestedSpecialization(member.name, nestedStruct.key.CanonicalName()))]
							ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
							Continue
						End If
						If member.isStatic Then ir.staticFields :+ [irField] Else ir.fields :+ [irField]
					End If
					If irField.initializer And Not SupportedFieldInitializer(irField.initializer, ir) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3033", TBccMessages.GenericFieldInitializerOnRequiresClosedSupportedLiteralNumericOperator(member.name))]
						ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
					End If
				Case TEMPLATE_MEMBER_METHOD
					If member.name.ToLower() = "new" Then
						' Do not flatten a base constructor as though its body were
						' declared on the derived Type. Explicit derived New bodies
						' retain canonical delegation edges; inherited overloads are
						' added later as derived allocation forwarders.
						If memberNode <> ir.specialization Then Continue
						Local constructor:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
						constructor.name = member.name
						constructor.visibility = member.visibility
						constructor.metadata = member.metadata
						constructor.returnType = TTemplateTypeSubstitution.Apply(member.semanticType, memberNode.key.typeArguments)
						constructor.receiverType = ReceiverTypeForSpecialization(ir.specialization)
						constructor.receiverIsStruct = ir.isStruct
						constructor.parameters = SubstituteParameters(member.parameters, memberNode.key.typeArguments)
						constructor.signatureKey = ConstructorSignatureKey(constructor.parameters)
						constructor.body = SubstituteNode(member.body, memberNode.key.typeArguments)
						constructor.source = member.source
						constructor.declaringSpecialization = memberNode
						Local supportedConstructorParameters:Int = True
						For Local parameter:TGenericTemplateValueParameter = EachIn constructor.parameters
							Local supportedParameter:Int
							If ir.isStruct Then supportedParameter = SupportedStructConstructorParameter(parameter, ir) Else supportedParameter = SupportedCallableParameter(parameter, ir)
							If Not supportedParameter Then
								diagnostics :+ [TCompilerDiagnostic.Create("BMXC3016", TBccMessages.GenericConstructorParameterSpecializesOutsideSupportedValueVarAbi(parameter.name))]
								ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
								supportedConstructorParameters = False
							End If
						Next
						If supportedConstructorParameters Then
							Local duplicateConstructorSignature:Int
							For Local existingConstructor:TCompilerGenericMethodIr = EachIn ir.constructors
								If existingConstructor.signatureKey = constructor.signatureKey Then
									duplicateConstructorSignature = True
									Exit
								End If
							Next
							If duplicateConstructorSignature Then
								diagnostics :+ [TCompilerDiagnostic.Create("BMXC3015", TBccMessages.GenericConstructorOverloadsCollapseCanonicalSignatureSpecialization(constructor.signatureKey))]
								ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
							Else
								ir.constructors :+ [constructor]
							End If
						End If
						Continue
					End If
					Local irMethod:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
					irMethod.name = member.name
					irMethod.isDestructor = member.name.ToLower() = "delete"
					If irMethod.isDestructor And ir.isStruct Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3016", TBccMessages.GenericStructDestructorSupportedValueLifetimeAbi())]
						ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
						Continue
					End If
					irMethod.abiName = TCompilerAbiNamer.Sanitize(memberNode.readableAbiName + "_" + member.name)
					If Not irMethod.isDestructor Then
						Local slotOrdinal:Int
						For Local existingSlot:TCompilerGenericMethodIr = EachIn ir.methods
							If Not existingSlot.isDestructor Then slotOrdinal :+ 1
						Next
						irMethod.slotName = TCompilerAbiNamer.Sanitize("m_" + member.name.ToLower() + "_" + slotOrdinal)
					End If
					irMethod.visibility = member.visibility
					irMethod.metadata = member.metadata
					irMethod.returnType = TTemplateTypeSubstitution.Apply(member.semanticType, memberNode.key.typeArguments)
					irMethod.receiverType = ReceiverTypeForSpecialization(ir.specialization)
					irMethod.receiverIsStruct = ir.isStruct
					irMethod.isStatic = member.isStatic
					irMethod.isTypeFunction = member.isTypeFunction
					irMethod.parameters = SubstituteParameters(member.parameters, memberNode.key.typeArguments)
					irMethod.signatureKey = MethodSignatureKey(irMethod)
					irMethod.body = SubstituteNode(member.body, memberNode.key.typeArguments)
					If Not ir.isStruct And memberNode.IsMethodDeferred(irMethod.signatureKey) And Not memberNode.IsMethodRequired(irMethod.signatureKey) Then
						irMethod.body = Null
						irMethod.isDeferredStub = True
					End If
					irMethod.source = member.source
					irMethod.declaringSpecialization = memberNode
					Local replacementIndex:Int = -1
					Local methodCollision:Int
					For Local methodIndex:Int = 0 Until ir.methods.length
						Local existingMethod:TCompilerGenericMethodIr = ir.methods[methodIndex]
						If existingMethod.name.ToLower() <> member.name.ToLower() Then Continue
						If existingMethod.declaringSpecialization <> memberNode And MethodSignaturesMatch(irMethod, existingMethod) Then
							replacementIndex = methodIndex
							irMethod.slotName = existingMethod.slotName
							Exit
						Else If existingMethod.declaringSpecialization = memberNode And MethodSignaturesMatch(irMethod, existingMethod) Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3014", TBccMessages.GenericMethodOverloadsCollapseCanonicalSignature(irMethod.signatureKey))]
							ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
							methodCollision = True
							Exit
						Else If existingMethod.declaringSpecialization = memberNode Then
							Local overloadSuffix:String = "__" + TCompilerStableDigest.Sha256(irMethod.signatureKey)[..12]
							If Not irMethod.abiName.EndsWith(overloadSuffix) Then irMethod.abiName = irMethod.abiName + overloadSuffix
						End If
					Next
					If methodCollision Then Continue
					If Not SupportedReturnType(irMethod.returnType, ir) Or (ir.isStruct And Not SupportedStructType(irMethod.returnType, True, ir)) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3012", TBccMessages.GenericMethodSpecializesUnsupportedReturnType(member.name, irMethod.returnType.CanonicalName()))]
						ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
					Else
						Local supportedParameters:Int = True
						For Local parameter:TGenericTemplateValueParameter = EachIn irMethod.parameters
							If Not SupportedParameterType(parameter.semanticType, ir) Or (ir.isStruct And Not SupportedStructType(parameter.semanticType, False, ir)) Then
								diagnostics :+ [TCompilerDiagnostic.Create("BMXC3016", TBccMessages.GenericMethodParameterSpecializesUnsupportedType(member.name, parameter.name, parameter.semanticType.CanonicalName()))]
								ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
								supportedParameters = False
							End If
						Next
						If supportedParameters Then
							If replacementIndex >= 0 Then ir.methods[replacementIndex] = irMethod Else ir.methods :+ [irMethod]
						End If
					End If
				Default
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3013", TBccMessages.GenericMemberUnsupportedTemplateMemberKind(member.name, member.kind))]
					ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
			End Select
		Next
		If memberNode = ir.specialization Then
			ir.declaredFieldStart = fieldStart
			ir.declaredFieldCount = ir.fields.length - fieldStart
		End If
		inheritancePath.Remove(memberNode.key.CanonicalName())
	End Function

	Function StaticFieldAbiName:String(node:TGenericSpecializationNode, name:String)
		If Not node Then Return ""
		Return TCompilerAbiNamer.Sanitize(node.readableAbiName + "_global_" + name.ToLower())
	End Function

	Function SupportedFieldInitializer:Int(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr)
		If Not node Then Return False
		' A canonical static name can omit a standalone semantic type in the
		' source-free tree. Resolve it against storage flattened so far before
		' applying the ordinary typed-expression checks below.
		If node.kind = TEMPLATE_NODE_NAME And SpecializationStaticField(node, ir) Then Return True
		If node.kind = TEMPLATE_NODE_MEMBER And node.children.length = 0 And SpecializationStaticField(node, ir) Then Return True
		If Not node.semanticType Then Return False
		Select node.kind
			Case TEMPLATE_NODE_LITERAL
				If TGenericSpecializationSupport.ScalarNumericType(node.semanticType) Then Return True
				If node.semanticType.kind = TEMPLATE_TYPE_BUILTIN Then
					Return node.semanticType.symbolName.ToLower() = "string" Or node.semanticType.symbolName.ToLower() = "object"
				End If
				Return node.semanticType.kind = TEMPLATE_TYPE_POINTER Or node.semanticType.kind = TEMPLATE_TYPE_NAMED
			Case TEMPLATE_NODE_OPERATOR
				If Not TGenericSpecializationSupport.ScalarNumericType(node.semanticType) Then Return False
				If node.children.length < 1 Or node.children.length > 2 Then Return False
			Case TEMPLATE_NODE_CONVERSION
				If Not TGenericSpecializationSupport.ScalarNumericType(node.semanticType) Then Return False
				If node.children.length <> 1 Then Return False
			Case TEMPLATE_NODE_NEW, TEMPLATE_NODE_CALL
				' Closed constructor and routine calls are validated by the same
				' specialization emitter used for method bodies. They are also valid
				' instance-field initialization expressions.
				Return True
			Case TEMPLATE_NODE_NAME, TEMPLATE_NODE_MEMBER
				Return False
			Default
				Return False
		End Select
		For Local child:TGenericTemplateNode = EachIn node.children
			If Not SupportedFieldInitializer(child, ir) Then Return False
		Next
		Return True
	End Function

	Function SpecializationStaticField:TCompilerGenericFieldIr(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr)
		If Not node Or Not ir Then Return Null
		For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
			If staticField.name.ToLower() = node.valueText.ToLower() Then Return staticField
		Next
		Return Null
	End Function

	Function SubstituteParameters:TGenericTemplateValueParameter[](parameters:TGenericTemplateValueParameter[], arguments:TTemplateTypeReference[])
		Local result:TGenericTemplateValueParameter[] = New TGenericTemplateValueParameter[parameters.length]
		For Local index:Int = 0 Until parameters.length
			Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
			parameter.name = parameters[index].name
			parameter.ordinal = parameters[index].ordinal
			parameter.semanticType = TTemplateTypeSubstitution.Apply(parameters[index].semanticType, arguments)
			parameter.passingMode = parameters[index].passingMode
			parameter.optional = parameters[index].optional
			parameter.defaultValue = SubstituteNode(parameters[index].defaultValue, arguments)
			parameter.source = parameters[index].source
			result[index] = parameter
		Next
		Return result
	End Function

	Function SubstituteNode:TGenericTemplateNode(node:TGenericTemplateNode, arguments:TTemplateTypeReference[])
		If Not node Then Return Null
		Local result:TGenericTemplateNode = New TGenericTemplateNode
		result.kind = node.kind
		result.identity = node.identity
		result.semanticType = TTemplateTypeSubstitution.Apply(node.semanticType, arguments)
		result.referencedSymbol = node.referencedSymbol
		result.source = node.source
		result.valueText = node.valueText
		result.runtimeDispatchKind = node.runtimeDispatchKind
		result.runtimeDispatchIndex = node.runtimeDispatchIndex
		result.children = New TGenericTemplateNode[node.children.length]
		For Local index:Int = 0 Until node.children.length
			result.children[index] = SubstituteNode(node.children[index], arguments)
		Next
		If result.kind = TEMPLATE_NODE_CALL And result.children.length And result.children[0] And result.children[0].kind = TEMPLATE_NODE_BLOCK And result.children[0].valueText = "deferred-routine-candidates" Then
			ResolveDeferredRoutineCall(result)
		End If
		Return result
	End Function

	Function IndexReferencedSpecializations(ir:TCompilerGenericSpecializationIr)
		For Local edge:TGenericSpecializationEdge = EachIn ir.specialization.outgoing
			If Not edge Or Not edge.target Then Continue
			AddReferencedSpecialization(ir, edge.target)
		Next
	End Function

	Function AddReferencedSpecialization(ir:TCompilerGenericSpecializationIr, node:TGenericSpecializationNode)
		If Not ir Then Return
		If Not node Then Return
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If referenced = node Then Return
		Next
		ir.referencedSpecializations :+ [node]
		If Not node.artifact.identity Or node.artifact.identity.declarationKind <> GENERIC_DECLARATION_ROUTINE Then
			ir.referencedTypesByCanonicalName.Insert(ClosedNamedTypeCanonicalName(node), node)
		End If
		For Local edge:TGenericSpecializationEdge = EachIn node.outgoing
			If edge And edge.target Then AddReferencedSpecialization(ir, edge.target)
		Next
	End Function

	Function ClosedNamedTypeCanonicalName:String(node:TGenericSpecializationNode)
		Local result:String = node.artifact.identity.moduleName.ToLower() + "::" + node.artifact.identity.qualifiedName.ToLower() + "<"
		For Local index:Int = 0 Until node.key.typeArguments.length
			If index Then result :+ ","
			result :+ node.key.typeArguments[index].CanonicalName()
		Next
		Return result + ">"
	End Function

	Function ReferencedSpecialization:TGenericSpecializationNode(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not value Or Not ir Or value.kind <> TEMPLATE_TYPE_NAMED Then Return Null
		If SpecializationMatchesType(ir.specialization, value) Then Return ir.specialization
		Local direct:TGenericSpecializationNode = TGenericSpecializationNode(ir.referencedTypesByCanonicalName.ValueForKey(value.CanonicalName().ToLower()))
		If direct Then Return direct
		For Local candidate:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If SpecializationMatchesType(candidate, value) Then Return candidate
		Next
		Return Null
	End Function

	Function SpecializationMatchesType:Int(candidate:TGenericSpecializationNode, value:TTemplateTypeReference)
		If Not candidate Or Not candidate.artifact Or Not candidate.artifact.identity Or Not value Then Return False
		If candidate.artifact.identity.qualifiedName.ToLower() <> value.symbolName.ToLower() Then Return False
		If value.moduleName.length And candidate.artifact.identity.moduleName.ToLower() <> value.moduleName.ToLower() Then Return False
		If candidate.key.typeArguments.length <> value.arguments.length Then Return False
		For Local index:Int = 0 Until value.arguments.length
			If candidate.key.typeArguments[index].CanonicalName() <> value.arguments[index].CanonicalName() Then Return False
		Next
		Return True
	End Function

	Function SupportedType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If Not value Then Return False
		If value.kind = TEMPLATE_TYPE_CALLABLE Then Return SupportedCallableType(value, ir)
		If value.kind = TEMPLATE_TYPE_CLOSURE Then Return SupportedClosureType(value, ir)
		If value.kind = TEMPLATE_TYPE_POINTER Then Return SupportedPointerType(value)
		If value.kind = TEMPLATE_TYPE_NAMED Then
			If value.runtimeKind = TEMPLATE_RUNTIME_CLASS Or value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Or value.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
				If value.runtimeAbiName.length Then Return True
				Return ReferencedSpecialization(value, ir) <> Null
			End If
			If value.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return EnumValueTypeSupported(value.runtimeValueType)
			Return ReferencedSpecialization(value, ir) <> Null
		End If
		If value.kind = TEMPLATE_TYPE_ARRAY Then Return SupportedManagedArrayType(value, ir)
		If value.kind <> TEMPLATE_TYPE_BUILTIN Then Return False
		Select value.symbolName.ToLower()
			Case "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t", "float", "double", "string", "object", "void"
				Return True
		End Select
		Return False
	End Function

	Function SupportedClosureType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If Not value Or value.kind <> TEMPLATE_TYPE_CLOSURE Or Not value.elementType Then Return False
		If value.arguments.length <> value.callableParameterModes.length Or value.arguments.length <> value.callableParameterNames.length Then Return False
		If Not SupportedReturnType(value.elementType, ir) Then Return False
		For Local index:Int = 0 Until value.arguments.length
			If Not SupportedParameterType(value.arguments[index], ir) Then Return False
			If value.callableParameterModes[index] <> PARAMETER_PASS_VALUE And value.callableParameterModes[index] <> PARAMETER_PASS_VAR Then Return False
		Next
		Return True
	End Function

	Function SupportedCallableType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If Not value Or value.kind <> TEMPLATE_TYPE_CALLABLE Or Not value.elementType Then Return False
		If value.elementType.kind = TEMPLATE_TYPE_CALLABLE Or Not SupportedReturnType(value.elementType, ir) Then Return False
		If value.arguments.length <> value.callableParameterModes.length Then Return False
		For Local index:Int = 0 Until value.arguments.length
			If value.arguments[index].kind = TEMPLATE_TYPE_CALLABLE Or Not SupportedParameterType(value.arguments[index], ir) Then Return False
			If value.callableParameterModes[index] <> PARAMETER_PASS_VALUE And value.callableParameterModes[index] <> PARAMETER_PASS_VAR Then Return False
		Next
		Return True
	End Function

	Function SupportedPointerType:Int(value:TTemplateTypeReference)
		If Not value Or value.kind <> TEMPLATE_TYPE_POINTER Or Not value.elementType Then Return False
		If value.elementType.kind = TEMPLATE_TYPE_POINTER Then Return SupportedPointerType(value.elementType)
		If value.elementType.kind = TEMPLATE_TYPE_BUILTIN Then
			Select value.elementType.symbolName.ToLower()
				Case "void", "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t", "float", "double"
					Return True
			End Select
		End If
		If value.elementType.kind = TEMPLATE_TYPE_NAMED Then
			If value.elementType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then Return value.elementType.runtimeAbiName.length > 0
			If value.elementType.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return EnumValueTypeSupported(value.elementType.runtimeValueType)
		End If
		Return False
	End Function

	Function SupportedManagedArrayType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If Not value Or value.kind <> TEMPLATE_TYPE_ARRAY Or value.rank <= 0 Or Not value.elementType Then Return False
		If value.elementType.kind = TEMPLATE_TYPE_CLOSURE Then Return SupportedClosureType(value.elementType, ir)
		If value.elementType.kind = TEMPLATE_TYPE_POINTER Then Return SupportedPointerType(value.elementType)
		If value.elementType.kind = TEMPLATE_TYPE_BUILTIN Then
			Select value.elementType.symbolName.ToLower()
				Case "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t", "float", "double", "string", "object"
					Return True
			End Select
		End If
		If value.elementType.kind = TEMPLATE_TYPE_ARRAY Then Return SupportedManagedArrayType(value.elementType, ir)
		If value.elementType.kind = TEMPLATE_TYPE_NAMED Then
			If value.elementType.runtimeKind = TEMPLATE_RUNTIME_ENUM Then Return EnumValueTypeSupported(value.elementType.runtimeValueType)
			Local referenced:TGenericSpecializationNode = ReferencedSpecialization(value.elementType, ir)
				If value.elementType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then Return value.elementType.runtimeAbiName.length > 0 Or (referenced And referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT)
				If value.elementType.runtimeKind = TEMPLATE_RUNTIME_CLASS Or value.elementType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Then Return value.elementType.runtimeAbiName.length > 0 Or (referenced And referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT)
			Return referenced And referenced.artifact.typeDeclarationKind <> GENERIC_TYPE_DECLARATION_STRUCT
		End If
		Return False
	End Function

	Function SupportedStaticArrayType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		If Not value Or value.kind <> TEMPLATE_TYPE_STATIC_ARRAY Or value.staticArrayLength <= 0 Or Not value.elementType Then Return False
		If value.elementType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then Return False
		Return SupportedType(value.elementType, ir)
	End Function

	Function SupportedParameterType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		Return SupportedType(value, ir) Or SupportedStaticArrayType(value, ir) Or (value And value.kind = TEMPLATE_TYPE_NAMED And (value.runtimeKind = TEMPLATE_RUNTIME_CLASS Or value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE))
	End Function

	Function SupportedCallableParameter:Int(parameter:TGenericTemplateValueParameter, ir:TCompilerGenericSpecializationIr = Null)
		If Not parameter Or Not SupportedParameterType(parameter.semanticType, ir) Then Return False
		If parameter.passingMode <> PARAMETER_PASS_VALUE And parameter.passingMode <> PARAMETER_PASS_VAR Then Return False
		' A StaticArray value already lowers as an address-shaped ABI value.
		' Production BlitzMax explicitly rejects Var on a StaticArray parameter:
		' the ordinary StaticArray parameter already exposes its mutable cells.
		' Keep that language rule rather than inventing a pointer-to-array ABI.
		If parameter.passingMode = PARAMETER_PASS_VAR And parameter.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then Return False
		If parameter.passingMode = PARAMETER_PASS_VAR And parameter.optional Then Return False
		Return True
	End Function

	Function SupportedReturnType:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr = Null)
		Return SupportedType(value, ir) Or (value And value.kind = TEMPLATE_TYPE_NAMED And (value.runtimeKind = TEMPLATE_RUNTIME_CLASS Or value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE))
	End Function

	Function ScalarNumericTemplateType:Int(value:TTemplateTypeReference)
		If Not value Or value.kind <> TEMPLATE_TYPE_BUILTIN Then Return False
		Select value.symbolName.ToLower()
			Case "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t", "float", "double"
				Return True
		End Select
		Return False
	End Function

	Function EnumValueTypeSupported:Int(value:String)
		Select value.ToLower()
			Case "byte", "short", "int", "uint", "long", "ulong", "longint", "ulongint", "size_t"
				Return True
		End Select
		Return False
	End Function

	Function SupportedStructType:Int(value:TTemplateTypeReference, allowVoid:Int, ir:TCompilerGenericSpecializationIr)
		If Not value Then Return False
		If value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = "void" Then Return allowVoid
		If value.kind = TEMPLATE_TYPE_STATIC_ARRAY Then Return SupportedStaticArrayType(value, ir)
		Return SupportedType(value, ir)
	End Function

	Function SupportedStructConstructorParameter:Int(parameter:TGenericTemplateValueParameter, ir:TCompilerGenericSpecializationIr)
		Return SupportedCallableParameter(parameter, ir) And SupportedStructType(parameter.semanticType, False, ir)
	End Function

	Function FinalizeStructConstructors(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Then Return
		ir.constructor = Null
		If ir.constructors.length = 1 Then
			ir.constructor = ir.constructors[0]
			ir.constructors[0].abiName = ir.specialization.readableAbiName + "_New"
		Else
			For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
				Local sameArityCount:Int
				For Local candidate:TCompilerGenericMethodIr = EachIn ir.constructors
					If candidate.parameters.length = constructor.parameters.length Then sameArityCount :+ 1
				Next
				constructor.abiName = ir.specialization.readableAbiName + "_New__A" + constructor.parameters.length
				If sameArityCount > 1 Then
					constructor.abiName = constructor.abiName + "_" + ConstructorSignatureReadable(constructor.parameters) + "_" + TCompilerStableDigest.Sha256(constructor.signatureKey)[..12]
				End If
			Next
		End If
		LinkConstructorDelegations(ir, "Struct", diagnostics)
	End Function

	Function FinalizeTypeConstructor(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Then Return
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			constructor.abiName = ir.specialization.readableAbiName + "_New__A" + constructor.parameters.length + "_" + ConstructorSignatureReadable(constructor.parameters) + "_" + TCompilerStableDigest.Sha256(constructor.signatureKey)[..12]
			If constructor.parameters.length = 0 Then ir.constructor = constructor
		Next
		If Not ir.constructor And ir.constructors.length = 1 Then ir.constructor = ir.constructors[0]
		LinkConstructorDelegations(ir, "Type", diagnostics)
	End Function

	Function InheritTypeConstructors(ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ir Then Return
		Local baseConstructors:TCompilerGenericMethodIr[]
		If ir.baseSpecialization Then
			Local baseIr:TCompilerGenericSpecializationIr = Lower(ir.baseSpecialization, diagnostics)
			If Not baseIr Or ir.baseSpecialization.state = GENERIC_SPECIALIZATION_FAILED Then
				ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
				Return
			End If
			baseConstructors = baseIr.constructors
		Else If ir.ordinaryBase Then
			baseConstructors = ir.ordinaryBase.constructors
		End If
		For Local baseConstructor:TCompilerGenericMethodIr = EachIn baseConstructors
			' Explicit parameterless constructors participate in inheritance just like
			' parameterized overloads. When the base declares no such constructor the
			' derived specialization still retains its implicit default construction path.
			If Not baseConstructor Then Continue
			If ir.baseSpecialization And Not baseConstructor.parameters.length Then
				' A declared constructor without explicit delegation still runs
				' the base default body after layout initialization.
				For Local ownConstructor:TCompilerGenericMethodIr = EachIn ir.constructors
					If ownConstructor.isInheritedConstructorForwarder Then Continue
					Local body:TGenericTemplateNode = ownConstructor.body
					If body And body.children.length And body.children[0].kind = TEMPLATE_NODE_CONSTRUCTOR_DELEGATION Then Continue
					ownConstructor.delegatedConstructor = baseConstructor
					ownConstructor.delegatedConstructorSpecialization = ir.baseSpecialization
				Next
			End If
			Local shadowed:Int
			For Local ownConstructor:TCompilerGenericMethodIr = EachIn ir.constructors
				If ownConstructor.signatureKey = baseConstructor.signatureKey Then shadowed = True; Exit
			Next
			If shadowed Then Continue
			Local constructor:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
			constructor.name = "New"
			constructor.visibility = baseConstructor.visibility
			constructor.metadata = baseConstructor.metadata
			constructor.returnType = baseConstructor.returnType
			constructor.receiverType = ReceiverTypeForSpecialization(ir.specialization)
			constructor.parameters = SubstituteParameters(baseConstructor.parameters, New TTemplateTypeReference[0])
			constructor.signatureKey = ConstructorSignatureKey(constructor.parameters)
			constructor.body = New TGenericTemplateNode
			constructor.body.kind = TEMPLATE_NODE_BLOCK
			constructor.source = baseConstructor.source
			constructor.declaringSpecialization = ir.specialization
			If baseConstructor.ordinaryConstructorAbiName.length Then
				constructor.ordinaryConstructorAbiName = baseConstructor.ordinaryConstructorAbiName
				constructor.ordinaryConstructorOwner = baseConstructor.ordinaryConstructorOwner
			Else
				constructor.delegatedConstructor = baseConstructor
				constructor.delegatedConstructorSpecialization = ir.baseSpecialization
			End If
			constructor.isInheritedConstructorForwarder = True
			ir.constructors :+ [constructor]
		Next
	End Function

	Function LinkConstructorDelegations(ir:TCompilerGenericSpecializationIr, declarationName:String, diagnostics:TCompilerDiagnostic[] Var)
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			If Not constructor.body Or constructor.body.kind <> TEMPLATE_NODE_BLOCK Or Not constructor.body.children.length Then Continue
			Local delegation:TGenericTemplateNode = constructor.body.children[0]
			If delegation.kind <> TEMPLATE_NODE_CONSTRUCTOR_DELEGATION Then Continue
			If delegation.children.length <> 2 Or delegation.children[0].kind <> TEMPLATE_NODE_BLOCK Or delegation.children[0].valueText <> "signature" Or delegation.children[1].kind <> TEMPLATE_NODE_BLOCK Or delegation.children[1].valueText <> "arguments" Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3015", TBccMessages.GenericConstructorDelegationInvalidCanonicalTemplateShape(declarationName))]
				ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
				Continue
			End If
			Local signatureParameters:TGenericTemplateValueParameter[] = New TGenericTemplateValueParameter[delegation.children[0].children.length]
			For Local index:Int = 0 Until signatureParameters.length
				Local signatureNode:TGenericTemplateNode = delegation.children[0].children[index]
				Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
				parameter.ordinal = index
				parameter.semanticType = signatureNode.semanticType
				parameter.passingMode = Int(signatureNode.valueText)
				signatureParameters[index] = parameter
			Next
			Local targetSignature:String = ConstructorSignatureKey(signatureParameters)
			Local targetIr:TCompilerGenericSpecializationIr = ir
			Local delegatesToBase:Int = delegation.valueText = "super"
			If Not delegatesToBase And ir.baseSpecialization And delegation.referencedSymbol Then
				Local selectedOwner:String = delegation.referencedSymbol.qualifiedName.ToLower()
				Local baseOwner:String = ir.baseSpecialization.artifact.identity.qualifiedName.ToLower()
				If selectedOwner = baseOwner + ".new" Then delegatesToBase = True
			End If
			If delegatesToBase Then
				If ir.isStruct Or Not ir.baseSpecialization Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3015", TBccMessages.GenericSuperNewDelegationCanonicalBaseSpecialization(declarationName))]
					ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
					Continue
				End If
				targetIr = Lower(ir.baseSpecialization, diagnostics)
				If Not targetIr Then
					ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
					Continue
				End If
			End If
			For Local candidate:TCompilerGenericMethodIr = EachIn targetIr.constructors
				If candidate.signatureKey = targetSignature Then constructor.delegatedConstructor = candidate; Exit
			Next
			If Not constructor.delegatedConstructor Then
				Local retainedSignatures:String
				For Local candidate:TCompilerGenericMethodIr = EachIn targetIr.constructors
					If retainedSignatures.length Then retainedSignatures :+ ", "
					retainedSignatures :+ candidate.signatureKey
				Next
				If Not retainedSignatures.length Then retainedSignatures = "<none>"
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3015", TBccMessages.GenericConstructorDelegationTargetNotRetainedSpecializationRetainedConstructors(declarationName, targetSignature, retainedSignatures))]
				ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
				Continue
			End If
			constructor.delegatedConstructorSpecialization = targetIr.specialization
			constructor.delegationArguments = delegation.children[1].children
			If constructor.delegationArguments.length <> constructor.delegatedConstructor.parameters.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3015", TBccMessages.GenericConstructorDelegationArgumentsButRequires(declarationName, targetSignature, constructor.delegationArguments.length, constructor.delegatedConstructor.parameters.length))]
				ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
				constructor.delegatedConstructor = Null
				constructor.delegationArguments = New TGenericTemplateNode[0]
			End If
		Next
		Local completed:TMap = New TMap
		Local visiting:TMap = New TMap
		For Local constructor:TCompilerGenericMethodIr = EachIn ir.constructors
			ValidateConstructorDelegation(constructor, ir, declarationName, completed, visiting, diagnostics)
		Next
	End Function

	Function ValidateConstructorDelegation(constructor:TCompilerGenericMethodIr, ir:TCompilerGenericSpecializationIr, declarationName:String, completed:TMap, visiting:TMap, diagnostics:TCompilerDiagnostic[] Var)
		If Not constructor Or completed.Contains(constructor.signatureKey) Then Return
		If visiting.Contains(constructor.signatureKey) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3015", TBccMessages.GenericRecursiveGenericConstructorDelegationInvolvingCanonicalSignature(declarationName, constructor.signatureKey))]
			ir.specialization.state = GENERIC_SPECIALIZATION_FAILED
			Return
		End If
		visiting.Insert(constructor.signatureKey, constructor)
		If constructor.delegatedConstructor And constructor.delegatedConstructorSpecialization = ir.specialization Then ValidateConstructorDelegation(constructor.delegatedConstructor, ir, declarationName, completed, visiting, diagnostics)
		visiting.Remove(constructor.signatureKey)
		completed.Insert(constructor.signatureKey, constructor)
	End Function

	Function MethodSignatureKey:String(routine:TCompilerGenericMethodIr)
		If Not routine Then Return ""
		Local result:String = routine.name.ToLower() + "("
		For Local index:Int = 0 Until routine.parameters.length
			If index Then result :+ ","
			If routine.parameters[index].passingMode = PARAMETER_PASS_VAR Then result :+ "var:" Else result :+ "value:"
			If routine.parameters[index].semanticType Then result :+ routine.parameters[index].semanticType.CanonicalName() Else result :+ "?"
		Next
		result :+ "):"
		If routine.returnType Then result :+ routine.returnType.CanonicalName() Else result :+ "?"
		Return result
	End Function

	Function ConstructorSignatureKey:String(parameters:TGenericTemplateValueParameter[])
		Local result:String = "new("
		For Local index:Int = 0 Until parameters.length
			If index Then result :+ ","
			If parameters[index].passingMode = PARAMETER_PASS_VAR Then result :+ "var:" Else result :+ "value:"
			If parameters[index].semanticType Then result :+ parameters[index].semanticType.CanonicalName() Else result :+ "?"
		Next
		Return result + ")"
	End Function

	Function ConstructorSignatureReadable:String(parameters:TGenericTemplateValueParameter[])
		Local result:String
		For Local parameter:TGenericTemplateValueParameter = EachIn parameters
			If result.length Then result :+ "_"
			If parameter.passingMode = PARAMETER_PASS_VAR Then result :+ "var_"
			If parameter.semanticType Then result :+ TCompilerAbiNamer.Sanitize(parameter.semanticType.CanonicalName()) Else result :+ "unknown"
		Next
		If Not result.length Then Return "void"
		Return result
	End Function

	Function HasZeroArgumentStructConstruction:Int(artifact:TGenericTemplateArtifact)
		If Not artifact Then Return False
		Local hasExplicitConstructor:Int
		For Local member:TGenericTemplateMember = EachIn artifact.members
			If member.kind <> TEMPLATE_MEMBER_METHOD Or member.name.ToLower() <> "new" Then Continue
			hasExplicitConstructor = True
			If member.parameters.length = 0 Then Return True
		Next
		Return Not hasExplicitConstructor
	End Function
End Type
