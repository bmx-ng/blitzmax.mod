' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"
Import "generic_c_types.bmx"

Type TGenericCClosures
	Function ClosureCallHelperName:String(value:TTemplateTypeReference)
		If Not value Then Return "bmx_closure_call_invalid"
		Return "bmx_closure_call_" + TCompilerStableDigest.Sha256(value.CanonicalName())[..16]
	End Function

	Function ClosureRuntimeDeclaration:String()
		Return "#ifndef BMX_BBCLOSURE_DEFINED~n#define BMX_BBCLOSURE_DEFINED~ntypedef struct BBClosure {~n    BBObject object;~n    BBFuncPtr invoke;~n    BBOBJECT environment;~n} BBClosure;~n#endif~n~n#ifndef BMX_BCC2_GENERIC_CLOSEABLE_ITERATOR_DEFINED~n#define BMX_BCC2_GENERIC_CLOSEABLE_ITERATOR_DEFINED~nextern const struct BBInterface brl_blitz_ICloseable_ifc;~nstruct BCC2_GenericCloseableIteratorMethods { void (*m_Close)(BBOBJECT); };~n#endif~n~n"
	End Function

	Function LocalRoutineAbiName:String(ownerMethod:TCompilerGenericMethodIr, signature:TGenericTemplateNode, fallbackName:String)
		Local ownerName:String
		If ownerMethod Then
			ownerName = ownerMethod.localRoutineOwnerAbiName
			If Not ownerName.length Then ownerName = ownerMethod.abiName
		End If
		Local routineName:String = fallbackName
		If signature And signature.referencedSymbol And signature.referencedSymbol.qualifiedName.length Then routineName = signature.referencedSymbol.qualifiedName
		Local identity:String
		If signature Then identity = signature.identity
		Local digest:String = TCompilerStableDigest.Sha256(identity)
		Return TCompilerAbiNamer.Sanitize(ownerName + "_local_" + routineName + "_" + digest[..12])
	End Function

	Function CollectLocalRoutineSignatures(node:TGenericTemplateNode, seen:TMap, signatures:TGenericTemplateNode[] Var)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_CALL And node.children.length And node.children[0].kind = TEMPLATE_NODE_BLOCK And node.children[0].valueText = "local-routine-signature" Then
			Local signature:TGenericTemplateNode = node.children[0]
			If signature.identity.length And Not seen.Contains(signature.identity) Then
				seen.Insert(signature.identity, signature)
				signatures :+ [signature]
			End If
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectLocalRoutineSignatures(child, seen, signatures)
		Next
	End Function

	Function LocalRoutineIr:TCompilerGenericMethodIr(ownerMethod:TCompilerGenericMethodIr, signature:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ownerMethod Or Not signature Or signature.valueText <> "local-routine-signature" Or Not signature.identity.length Or signature.children.length < 1 Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3068", TBccMessages.GenericLocalRoutineInvalidCanonicalHelperRecord())]
			Return Null
		End If
		Local result:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
		If signature.referencedSymbol Then result.name = signature.referencedSymbol.qualifiedName
		If Not result.name.length Then result.name = "local"
		result.abiName = LocalRoutineAbiName(ownerMethod, signature, result.name)
		result.localRoutineOwnerAbiName = ownerMethod.localRoutineOwnerAbiName
		If Not result.localRoutineOwnerAbiName.length Then result.localRoutineOwnerAbiName = ownerMethod.abiName
		result.returnType = signature.semanticType
		result.source = signature.source
		result.body = signature.children[signature.children.length - 1]
		result.coverageName = "Local Function " + result.name + " in " + TGenericCTypes.GenericCoverageFunctionName(ownerMethod, ir)
		If result.source And result.source.line > 0 Then result.coverageName :+ " at line " + result.source.line
		If result.source And result.source.column > 0 Then result.coverageName :+ " column " + result.source.column
		If Not TCompilerGenericSpecializationLowerer.SupportedType(result.returnType, ir) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3068", TBccMessages.GenericLocalRoutineSupportedClosedResultAbi(result.name))]
			Return Null
		End If
		For Local index:Int = 0 Until signature.children.length - 1
			Local parameterNode:TGenericTemplateNode = signature.children[index]
			If Not parameterNode Or parameterNode.kind <> TEMPLATE_NODE_DECLARATION Or Not parameterNode.valueText.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3068", TBccMessages.GenericLocalRoutineInvalidCanonicalParameterRecord(result.name))]
				Return Null
			End If
			If parameterNode.valueText = "capture:self" Then
				result.receiverType = ownerMethod.receiverType
				result.receiverIsStruct = ownerMethod.receiverIsStruct Or ir.isStruct
				If Not result.receiverType And ir.specialization And ir.specialization.artifact And ir.specialization.artifact.identity Then
					result.receiverType = New TTemplateTypeReference
					result.receiverType.kind = TEMPLATE_TYPE_NAMED
					result.receiverType.moduleName = ir.specialization.artifact.identity.moduleName
					result.receiverType.symbolName = ir.specialization.artifact.identity.qualifiedName
					result.receiverType.runtimeAbiName = ir.specialization.readableAbiName
					If ir.isStruct Then result.receiverType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Else result.receiverType.runtimeKind = TEMPLATE_RUNTIME_CLASS
				End If
				Continue
			End If
			Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
			parameter.name = parameterNode.valueText
			If parameter.name.StartsWith("capture:outer:") Then parameter.name = parameter.name[14..]
			If parameterNode.valueText.StartsWith("capture:outer:") Then parameter.passingMode = PARAMETER_PASS_VAR Else parameter.passingMode = Int(parameterNode.identity)
			If Not parameter.passingMode Then parameter.passingMode = PARAMETER_PASS_VALUE
			parameter.semanticType = parameterNode.semanticType
			parameter.source = parameterNode.source
			parameter.optional = parameterNode.children.length > 0
			If parameter.optional Then parameter.defaultValue = parameterNode.children[0]
			If Not TCompilerGenericSpecializationLowerer.SupportedCallableParameter(parameter, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3068", TBccMessages.GenericLocalRoutineParameterSupportedClosedValueVarAbi(result.name, parameter.name))]
				Return Null
			End If
			result.parameters :+ [parameter]
		Next
		Local localNames:TMap = New TMap
		For Local parameter:TGenericTemplateValueParameter = EachIn result.parameters
			localNames.Insert(parameter.name.ToLower(), parameter)
		Next
		TGenericSpecializationSupport.CollectDeclaredLocalNames(result.body, localNames)
		Local capturedName:String = FirstUnknownLocalRoutineName(result.body, localNames)
		If capturedName.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3068", TBccMessages.GenericLocalRoutineCapturesOuterValueCanonicalLocalRoutineEnvironments(result.name, capturedName))]
			Return Null
		End If
		Return result
	End Function

	Function ContainsTemplateSelf:Int(node:TGenericTemplateNode, valueText:String = "")
		If Not node Then Return False
		If node.kind = TEMPLATE_NODE_SELF And (Not valueText.length Or node.valueText = valueText) Then Return True
		For Local child:TGenericTemplateNode = EachIn node.children
			If ContainsTemplateSelf(child, valueText) Then Return True
		Next
		Return False
	End Function

	Function FirstUnknownLocalRoutineName:String(node:TGenericTemplateNode, names:TMap)
		If Not node Then Return ""
		If node.kind = TEMPLATE_NODE_NAME And Not node.identity.length And Not names.Contains(node.valueText.ToLower()) Then Return node.valueText
		For Local child:TGenericTemplateNode = EachIn node.children
			Local result:String = FirstUnknownLocalRoutineName(child, names)
			If result.length Then Return result
		Next
		Return ""
	End Function

	Function CollectClosureLiterals(node:TGenericTemplateNode, seen:TMap, literals:TGenericTemplateNode[] Var)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL And node.identity.length And Not seen.Contains(node.identity) Then
			seen.Insert(node.identity, node)
			literals :+ [node]
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectClosureLiterals(child, seen, literals)
		Next
	End Function

	Function CollectClosureLiteralHierarchy(node:TGenericTemplateNode, parentLiteral:TGenericTemplateNode, seen:TMap, literals:TGenericTemplateNode[] Var, parents:TMap)
		If Not node Then Return
		Local activeParent:TGenericTemplateNode = parentLiteral
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL And node.identity.length Then
			If Not seen.Contains(node.identity) Then
				seen.Insert(node.identity, node)
				literals :+ [node]
				If parentLiteral Then parents.Insert(node, parentLiteral)
			End If
			activeParent = node
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectClosureLiteralHierarchy(child, activeParent, seen, literals, parents)
		Next
	End Function

	Function ClosureLiteralAbiName:String(ownerMethod:TCompilerGenericMethodIr, literal:TGenericTemplateNode)
		Local ownerName:String = "generic"
		If ownerMethod Then
			ownerName = ownerMethod.localRoutineOwnerAbiName
			If Not ownerName.length Then ownerName = ownerMethod.abiName
		End If
		Local literalKind:String = "_closure_"
		If literal And literal.semanticType And literal.semanticType.kind = TEMPLATE_TYPE_CALLABLE Then literalKind = "_function_"
		Return TCompilerAbiNamer.Sanitize(ownerName + literalKind + TCompilerStableDigest.Sha256(literal.identity)[..12])
	End Function

	Function ClosureLiteralIr:TCompilerGenericMethodIr(ownerMethod:TCompilerGenericMethodIr, literal:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local managed:Int = literal And literal.semanticType And literal.semanticType.kind = TEMPLATE_TYPE_CLOSURE
		Local thin:Int = literal And literal.semanticType And literal.semanticType.kind = TEMPLATE_TYPE_CALLABLE
		If Not literal Or literal.kind <> TEMPLATE_NODE_FUNCTION_LITERAL Or (Not managed And Not thin) Or (literal.children.length <> 2 And literal.children.length <> 3) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericFunctionLiteralInvalidCanonicalRecord())]
			Return Null
		End If
		Local signature:TGenericTemplateNode = literal.children[0]
		Local bodyIndex:Int = literal.children.length - 1
		Local captureBlock:TGenericTemplateNode
		If literal.children.length = 3 Then captureBlock = literal.children[1]
		Local expectedSignature:String = "function-literal-signature"
		If managed Then expectedSignature = "closure-literal-signature"
		If Not signature Or signature.kind <> TEMPLATE_NODE_BLOCK Or signature.valueText <> expectedSignature Or (captureBlock And (captureBlock.kind <> TEMPLATE_NODE_BLOCK Or captureBlock.valueText <> "closure-literal-captures")) Or Not literal.children[bodyIndex] Or literal.children[bodyIndex].kind <> TEMPLATE_NODE_BLOCK Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericFunctionLiteralInvalidSignatureBody())]
			Return Null
		End If
		If (managed And Not TCompilerGenericSpecializationLowerer.SupportedClosureType(literal.semanticType, ir)) Or (thin And Not TCompilerGenericSpecializationLowerer.SupportedCallableType(literal.semanticType, ir)) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericFunctionLiteralSupportedClosedAbi())]
			Return Null
		End If
		If thin And captureBlock Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC1240", TBccMessages.GenericThinFunctionLiteralRetainCanonicalCaptureEnvironment())]
			Return Null
		End If
		Local result:TCompilerGenericMethodIr = New TCompilerGenericMethodIr
		If managed Then result.name = "Closure" Else result.name = "<Function>"
		If ownerMethod Then
			result.closureDebugOwnerName = ownerMethod.closureDebugOwnerName
			If Not result.closureDebugOwnerName.length Then result.closureDebugOwnerName = ownerMethod.name
		End If
		If Not result.closureDebugOwnerName.length Then result.closureDebugOwnerName = "generic specialization"
		Local debugKind:String = "Function"
		If managed Then debugKind = "Closure"
		result.debugName = debugKind + " in " + result.closureDebugOwnerName
		If literal.source And literal.source.line > 0 Then result.debugName :+ " at line " + literal.source.line
		Local coverageOwnerName:String = TGenericCTypes.GenericCoverageFunctionName(ownerMethod, ir)
		If Not coverageOwnerName.length Then coverageOwnerName = result.closureDebugOwnerName
		result.coverageName = debugKind + " in " + coverageOwnerName
		If literal.source And literal.source.line > 0 Then result.coverageName :+ " at line " + literal.source.line
		If literal.source And literal.source.column > 0 Then result.coverageName :+ " column " + literal.source.column
		result.abiName = ClosureLiteralAbiName(ownerMethod, literal)
		result.localRoutineOwnerAbiName = result.abiName
		result.returnType = literal.semanticType.elementType
		result.source = literal.source
		result.body = literal.children[bodyIndex]
		result.isClosureInvoke = managed
		For Local parameterNode:TGenericTemplateNode = EachIn signature.children
			If Not parameterNode Or parameterNode.kind <> TEMPLATE_NODE_DECLARATION Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericFunctionLiteralInvalidParameterRecord())]
				Return Null
			End If
			Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
			parameter.name = parameterNode.valueText
			parameter.semanticType = parameterNode.semanticType
			parameter.passingMode = Int(parameterNode.identity)
			parameter.source = parameterNode.source
			If Not TCompilerGenericSpecializationLowerer.SupportedCallableParameter(parameter, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericFunctionLiteralParameterSupportedClosedAbi(parameter.name))]
				Return Null
			End If
			result.parameters :+ [parameter]
		Next
		Local capturesSelf:Int
		If captureBlock Then
			For Local captureNode:TGenericTemplateNode = EachIn captureBlock.children
				If Not captureNode Or captureNode.kind <> TEMPLATE_NODE_DECLARATION Or (captureNode.identity <> "closure-capture-local" And captureNode.identity <> "closure-capture-parameter" And captureNode.identity <> "closure-capture-self" And captureNode.identity <> "closure-capture-bound-receiver") Or Not captureNode.valueText.length Or Not captureNode.semanticType Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericClosureLiteralInvalidCaptureRecord())]
					Return Null
				End If
				If captureNode.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Or Not TCompilerGenericSpecializationLowerer.SupportedType(captureNode.semanticType, ir) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericClosureCaptureSupportedManagedEnvironmentAbi(captureNode.valueText))]
					Return Null
				End If
				Local capture:TCompilerGenericClosureCaptureIr = New TCompilerGenericClosureCaptureIr
				capture.name = captureNode.valueText
				capture.semanticType = captureNode.semanticType
				capture.isParameter = captureNode.identity = "closure-capture-parameter"
				capture.isSelf = captureNode.identity = "closure-capture-self"
				capture.isBoundReceiver = captureNode.identity = "closure-capture-bound-receiver"
				capture.source = captureNode.source
				If Not capture.isBoundReceiver Then
					Local captureActivation:TGenericTemplateNode = TGenericSpecializationSupport.InnermostActivationContainingSource(ownerMethod.body, capture.source)
					If captureActivation Then capture.activationIdentity = ClosureActivationIdentity(captureActivation)
				End If
				result.closureCaptures :+ [capture]
				If capture.isSelf Then capturesSelf = True
			Next
		End If
		If (ContainsTemplateSelf(result.body, "self") Or TGenericSpecializationSupport.ContainsImplicitSelfMember(result.body)) And Not capturesSelf Then
			If thin Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC1240", TBccMessages.GenericThinFunctionLiteralCaptureSelf())] Else diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericClosureLiteralSelfCaptureRecordMissing())]
			Return Null
		End If
		Local localNames:TMap = New TMap
		For Local parameter:TGenericTemplateValueParameter = EachIn result.parameters
			localNames.Insert(parameter.name.ToLower(), parameter)
		Next
		TGenericSpecializationSupport.CollectDeclaredLocalNames(result.body, localNames)
		For Local capture:TCompilerGenericClosureCaptureIr = EachIn result.closureCaptures
			localNames.Insert(capture.name.ToLower(), capture)
		Next
		Local capturedName:String = FirstUnknownLocalRoutineName(result.body, localNames)
		If capturedName.length Then
			If thin Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC1240", TBccMessages.GenericThinFunctionLiteralRefersOuterValue(capturedName))] Else diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericClosureLiteralOuterValueCaptureRecordMissing(capturedName))]
			Return Null
		End If
		Return result
	End Function

	Function ClosureActivationIdentity:String(node:TGenericTemplateNode)
		If Not node Then Return ""
		If node.kind = TEMPLATE_NODE_LOOP Then Return node.identity
		If node.kind = TEMPLATE_NODE_BLOCK And node.valueText = "catch-clause" Then Return "catch_" + TGenericCTypes.SourceIdentity(node)
		Return ""
	End Function

	Function BuildClosureEnvironment:TCompilerGenericClosureEnvironmentIr(ownerMethod:TCompilerGenericMethodIr, routines:TCompilerGenericMethodIr[], ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not ownerMethod Then Return Null
		Local result:TCompilerGenericClosureEnvironmentIr = ownerMethod.closureEnvironment
		If result Then
			Local retainedResult:Int
			For Local retainedEnvironment:TCompilerGenericClosureEnvironmentIr = EachIn ownerMethod.closureEnvironments
				If retainedEnvironment = result Then retainedResult = True; Exit
			Next
			If Not retainedResult Then ownerMethod.closureEnvironments :+ [result]
		End If
		Local needsParent:Int
		For Local routine:TCompilerGenericMethodIr = EachIn routines
			If Not routine Then Continue
			For Local capture:TCompilerGenericClosureCaptureIr = EachIn routine.closureCaptures
				If MethodOwnsClosureCapture(ownerMethod, capture) Then
					Local environment:TCompilerGenericClosureEnvironmentIr
					If capture.activationIdentity.length Then
						environment = TCompilerGenericClosureEnvironmentIr(ownerMethod.activationClosureEnvironments.ValueForKey(capture.activationIdentity))
						If Not environment Then
							environment = NewClosureEnvironment(ownerMethod, "_" + capture.activationIdentity)
							environment.activationIdentity = capture.activationIdentity
							environment.localName = "bmx_closure_environment_" + TCompilerAbiNamer.Sanitize(capture.activationIdentity)
							ownerMethod.activationClosureEnvironments.Insert(capture.activationIdentity, environment)
							ownerMethod.closureEnvironments :+ [environment]
						End If
					Else
						If Not result Then
							result = NewClosureEnvironment(ownerMethod, "")
							ownerMethod.closureEnvironments :+ [result]
						End If
						environment = result
					End If
					Local key:String = capture.name.ToLower()
					If Not environment.capturesByName.Contains(key) Then
						capture.abiName = TCompilerAbiNamer.Sanitize("capture_" + capture.name + "_" + TCompilerStableDigest.Sha256(key + ":" + capture.semanticType.CanonicalName() + ":" + capture.activationIdentity)[..12])
						environment.captures :+ [capture]
						environment.capturesByName.Insert(key, capture)
					End If
				Else
					needsParent = True
				End If
			Next
		Next
		If needsParent Then
			If Not ownerMethod.incomingClosureEnvironment Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericNestedGenericClosureCaptureEnclosingSpecializationEnvironment())]
				Return Null
			End If
			If Not result Then
				result = NewClosureEnvironment(ownerMethod, "")
				ownerMethod.closureEnvironments :+ [result]
			End If
			result.parent = ownerMethod.incomingClosureEnvironment
			result.parentFieldName = "capture_parent_" + TCompilerStableDigest.Sha256(result.parent.abiName)[..12]
		End If
		ownerMethod.closureEnvironment = result
		For Local environment:TCompilerGenericClosureEnvironmentIr = EachIn ownerMethod.closureEnvironments
			If Not environment.activationIdentity.length Then Continue
			Local parentIdentity:String = ParentActivationIdentity(ownerMethod.body, environment.activationIdentity)
			If parentIdentity.length Then environment.parent = TCompilerGenericClosureEnvironmentIr(ownerMethod.activationClosureEnvironments.ValueForKey(parentIdentity))
			If Not environment.parent Then environment.parent = result
			If environment.parent Then environment.parentFieldName = "capture_parent_" + TCompilerStableDigest.Sha256(environment.parent.abiName)[..12]
		Next
		For Local routine:TCompilerGenericMethodIr = EachIn routines
			If Not routine Or Not routine.closureCaptures.length Then Continue
			Local incoming:TCompilerGenericClosureEnvironmentIr = result
			For Local capture:TCompilerGenericClosureCaptureIr = EachIn routine.closureCaptures
				If Not capture.activationIdentity.length Then Continue
				Local candidate:TCompilerGenericClosureEnvironmentIr = TCompilerGenericClosureEnvironmentIr(ownerMethod.activationClosureEnvironments.ValueForKey(capture.activationIdentity))
				If candidate And (Not incoming Or EnvironmentDescendsFrom(candidate, incoming)) Then incoming = candidate
			Next
			routine.incomingClosureEnvironment = incoming
		Next
		Return result
	End Function

	Function NewClosureEnvironment:TCompilerGenericClosureEnvironmentIr(ownerMethod:TCompilerGenericMethodIr, suffix:String)
		Local environment:TCompilerGenericClosureEnvironmentIr = New TCompilerGenericClosureEnvironmentIr
		Local ownerName:String = ownerMethod.localRoutineOwnerAbiName
		If Not ownerName.length Then ownerName = ownerMethod.abiName
		environment.abiName = TCompilerAbiNamer.Sanitize(ownerName + "_closure_environment" + suffix)
		environment.localName = "bmx_closure_environment"
		Return environment
	End Function

	Function ParentActivationIdentity:String(node:TGenericTemplateNode, targetIdentity:String, parentIdentity:String = "")
		If Not node Or node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return ""
		Local activeParent:String = parentIdentity
		If TGenericSpecializationSupport.IsClosureActivationNode(node) Then
			Local identity:String = ClosureActivationIdentity(node)
			If identity = targetIdentity Then Return parentIdentity
			activeParent = identity
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			Local found:String = ParentActivationIdentity(child, targetIdentity, activeParent)
			If found.length Then Return found
		Next
		Return ""
	End Function

	Function EnvironmentDescendsFrom:Int(environment:TCompilerGenericClosureEnvironmentIr, ancestor:TCompilerGenericClosureEnvironmentIr)
		While environment
			If environment = ancestor Then Return True
			environment = environment.parent
		Wend
		Return False
	End Function

	Function MethodOwnsClosureCapture:Int(ownerMethod:TCompilerGenericMethodIr, capture:TCompilerGenericClosureCaptureIr)
		If Not ownerMethod Or Not capture Then Return False
		If capture.isBoundReceiver Then Return True
		If Not ownerMethod.isClosureInvoke Then Return True
		If capture.isSelf Then Return False
		For Local parameter:TGenericTemplateValueParameter = EachIn ownerMethod.parameters
			If parameter.name.ToLower() = capture.name.ToLower() Then Return True
		Next
		Return BodyDeclaresClosureCapture(ownerMethod.body, capture)
	End Function

	Function BodyDeclaresClosureCapture:Int(node:TGenericTemplateNode, capture:TCompilerGenericClosureCaptureIr)
		If Not node Or Not capture Then Return False
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return False
		If node.kind = TEMPLATE_NODE_DECLARATION And node.valueText.ToLower() = capture.name.ToLower() And TGenericSpecializationSupport.SourceContains(node.source, capture.source) Then Return True
		For Local child:TGenericTemplateNode = EachIn node.children
			If BodyDeclaresClosureCapture(child, capture) Then Return True
		Next
		Return False
	End Function

	Function ClosureCaptureForName:TCompilerGenericClosureCaptureIr(ownerMethod:TCompilerGenericMethodIr, name:String)
		If Not ownerMethod Then Return Null
		If ownerMethod.closureEnvironment Then
			Local ownedCapture:TCompilerGenericClosureCaptureIr = TCompilerGenericClosureCaptureIr(ownerMethod.closureEnvironment.capturesByName.ValueForKey(name.ToLower()))
			If ownedCapture Then Return ownedCapture
		End If
		If ownerMethod.isClosureInvoke Then
			Local capturedByRoutine:Int
			For Local routineCapture:TCompilerGenericClosureCaptureIr = EachIn ownerMethod.closureCaptures
				If routineCapture.name.ToLower() = name.ToLower() Then
					capturedByRoutine = True
					Exit
				End If
			Next
			If Not capturedByRoutine Then Return Null
		End If
		Local environment:TCompilerGenericClosureEnvironmentIr = ownerMethod.closureEnvironment
		If ownerMethod.isClosureInvoke Then environment = ownerMethod.incomingClosureEnvironment
		While environment
			Local capture:TCompilerGenericClosureCaptureIr = TCompilerGenericClosureCaptureIr(environment.capturesByName.ValueForKey(name.ToLower()))
			If capture Then Return capture
			environment = environment.parent
		Wend
		Return Null
	End Function

	Function ClosureEnvironmentField:String(environment:TCompilerGenericClosureEnvironmentIr, capture:TCompilerGenericClosureCaptureIr, castEnvironment:Int = False)
		If Not environment Or Not capture Then Return ""
		If castEnvironment Then Return "((struct " + environment.abiName + "_obj *)environment)->" + capture.abiName
		Return environment.localName + "->" + capture.abiName
	End Function

	Function ClosureCaptureExpression:String(ownerMethod:TCompilerGenericMethodIr, capture:TCompilerGenericClosureCaptureIr)
		If Not ownerMethod Or Not capture Then Return ""
		Local root:TCompilerGenericClosureEnvironmentIr = ownerMethod.closureEnvironment
		Local expression:String
		Local captureIsOwned:Int = root And root.capturesByName.ValueForKey(capture.name.ToLower()) = capture
		If ownerMethod.isClosureInvoke And Not captureIsOwned Then
			root = ownerMethod.incomingClosureEnvironment
			If root Then expression = "((struct " + root.abiName + "_obj *)environment)"
		Else If root Then
			expression = root.localName
		End If
		Local environment:TCompilerGenericClosureEnvironmentIr = root
		While environment
			If environment.capturesByName.ValueForKey(capture.name.ToLower()) = capture Then Return expression + "->" + capture.abiName
			If Not environment.parent Then Exit
			expression = "((struct " + environment.parent.abiName + "_obj *)" + expression + "->" + environment.parentFieldName + ")"
			environment = environment.parent
		Wend
		Return ""
	End Function

	Function ClosureSelfExpression:String(ownerMethod:TCompilerGenericMethodIr)
		If ownerMethod And ownerMethod.isIteratorRoutine And ownerMethod.iteratorSelfExpression.length Then Return ownerMethod.iteratorSelfExpression
		Local capture:TCompilerGenericClosureCaptureIr = ClosureCaptureForName(ownerMethod, "Self")
		If capture Then Return ClosureCaptureExpression(ownerMethod, capture)
		Return "self"
	End Function

	Function EmitClosureEnvironmentSupport:String(environment:TCompilerGenericClosureEnvironmentIr, ir:TCompilerGenericSpecializationIr)
		If Not environment Or (Not environment.captures.length And Not environment.parent) Then Return ""
		Local result:String = "struct " + environment.abiName + "_obj {~n    BBObject object;~n"
		If environment.parent Then result :+ "    BBOBJECT " + environment.parentFieldName + ";~n"
		For Local capture:TCompilerGenericClosureCaptureIr = EachIn environment.captures
			result :+ "    " + TGenericCTypes.CValueDeclaration(capture.semanticType, capture.abiName, ir) + ";~n"
		Next
		result :+ "};~n"
		Local firstFieldName:String = environment.parentFieldName
		If Not firstFieldName.length Then firstFieldName = environment.captures[0].abiName
		Local lastFieldName:String = environment.parentFieldName
		If environment.captures.length Then lastFieldName = environment.captures[environment.captures.length - 1].abiName
		Local fieldsOffset:String = "offsetof(struct " + environment.abiName + "_obj, " + firstFieldName + ")"
		Local objectSize:String = "offsetof(struct " + environment.abiName + "_obj, " + lastFieldName + ") - " + fieldsOffset + " + sizeof(((struct " + environment.abiName + "_obj *)0)->" + lastFieldName + ")"
		result :+ "static BBClass " + environment.abiName + "_class = {~n"
		result :+ "    &bbObjectClass, bbObjectFree, 0, sizeof(struct " + environment.abiName + "_obj),~n"
		result :+ "    bbObjectCtor, bbObjectDtor, bbObjectToString, bbObjectCompare, bbObjectSendMessage, bbObjectHashCode, bbObjectEquals,~n"
		result :+ "    0, 0, " + objectSize + ", 0, " + fieldsOffset + "~n};~n"
		result :+ "static struct " + environment.abiName + "_obj *" + environment.abiName + "_new(void) {~n"
		result :+ "    struct " + environment.abiName + "_obj *environment = (struct " + environment.abiName + "_obj *)bbObjectNew(&" + environment.abiName + "_class);~n"
		If environment.parent Then result :+ "    environment->" + environment.parentFieldName + " = (BBOBJECT)&bbNullObject;~n"
		For Local capture:TCompilerGenericClosureCaptureIr = EachIn environment.captures
			result :+ "    environment->" + capture.abiName + " = " + TGenericCTypes.DefaultValue(capture.semanticType, ir) + ";~n"
		Next
		result :+ "    return environment;~n}~n"
		result :+ "static BBClass " + environment.abiName + "_closure_class = {~n"
		result :+ "    &bbObjectClass, bbObjectFree, 0, sizeof(BBClosure),~n"
		result :+ "    bbObjectCtor, bbObjectDtor, bbObjectToString, bbObjectCompare, bbObjectSendMessage, bbObjectHashCode, bbObjectEquals,~n"
		result :+ "    0, 0, sizeof(BBOBJECT), 0, offsetof(BBClosure, environment)~n};~n"
		result :+ "static BBClosure *" + environment.abiName + "_closure_new(BBFuncPtr invoke, BBOBJECT environment) {~n"
		result :+ "    BBClosure *closure = (BBClosure *)bbObjectNew(&" + environment.abiName + "_closure_class);~n"
		result :+ "    closure->invoke = invoke;~n    closure->environment = environment;~n    return closure;~n}~n~n"
		Return result
	End Function

	Function BoundMethodReceiverCaptureNode:TGenericTemplateNode(literal:TGenericTemplateNode)
		If Not literal Or literal.kind <> TEMPLATE_NODE_FUNCTION_LITERAL Or literal.children.length <> 3 Then Return Null
		Local captureBlock:TGenericTemplateNode = literal.children[1]
		If Not captureBlock Or captureBlock.kind <> TEMPLATE_NODE_BLOCK Or captureBlock.valueText <> "closure-literal-captures" Then Return Null
		For Local capture:TGenericTemplateNode = EachIn captureBlock.children
			If capture And capture.identity = "closure-capture-bound-receiver" Then Return capture
		Next
		Return Null
	End Function

	Function EmitBoundMethodReceiverSupport:String(ownerMethod:TCompilerGenericMethodIr, literal:TGenericTemplateNode, routine:TCompilerGenericMethodIr, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		Local captureNode:TGenericTemplateNode = BoundMethodReceiverCaptureNode(literal)
		If Not captureNode Then Return ""
		Local environment:TCompilerGenericClosureEnvironmentIr = ClosureEnvironmentForCaptures(ownerMethod, routine.closureCaptures)
		If Not environment Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericComputedMethodReceiverSpecializationOwnedClosureEnvironment())]
			Return ""
		End If
		Local boundCapture:TCompilerGenericClosureCaptureIr = TCompilerGenericClosureCaptureIr(environment.capturesByName.ValueForKey(captureNode.valueText.ToLower()))
		If Not boundCapture Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericComputedMethodReceiverCanonicalClosureField())]
			Return ""
		End If
		Local result:String = "static BBClosure *" + routine.abiName + "_bind(" + TGenericCTypes.CValueDeclaration(boundCapture.semanticType, "receiver", ir) + ", struct " + environment.abiName + "_obj *source) {~n"
		result :+ "    struct " + environment.abiName + "_obj *bound = " + environment.abiName + "_new();~n"
		If environment.parent Then result :+ "    bound->" + environment.parentFieldName + " = source->" + environment.parentFieldName + ";~n"
		For Local capture:TCompilerGenericClosureCaptureIr = EachIn environment.captures
			If capture = boundCapture Then
				result :+ "    bound->" + capture.abiName + " = receiver;~n"
			Else
				result :+ "    bound->" + capture.abiName + " = source->" + capture.abiName + ";~n"
			End If
		Next
		result :+ "    return " + environment.abiName + "_closure_new((BBFuncPtr)&" + routine.abiName + ", (BBOBJECT)bound);~n}~n"
		Return result
	End Function

	Function RoutineGlobalStorageName:String(node:TGenericTemplateNode)
		Return "bmx_routine_global_" + node.identity["routine-global:".length..]
	End Function

	Function EmitRoutineGlobalStorage:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, seen:TMap)
		If Not node Then Return ""
		Local result:String
		If node.kind = TEMPLATE_NODE_DECLARATION And TGenericSpecializationSupport.IsRoutineGlobal(node) And Not seen.Contains(node.identity) Then
			seen.Insert(node.identity, node)
			Local value:TTemplateTypeReference = node.semanticType
			If Not TCompilerGenericSpecializationLowerer.SupportedType(value, ir) And Not TCompilerGenericSpecializationLowerer.SupportedStaticArrayType(value, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericRoutineGlobalValueAbiUnsupported(node.valueText))]
				Return ""
			End If
			Local managedType:TTemplateTypeReference = value
			If value.kind = TEMPLATE_TYPE_STATIC_ARRAY Then managedType = value.elementType
			If TGenericCTypes.EmbeddedTarget(ir) And (TGenericCTypes.ManagedReferenceType(managedType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(managedType, ir)) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericEmbeddedRoutineGlobalRequiresPersistentRoots(node.valueText))]
				Return ""
			End If
			result = "static " + TGenericCTypes.CStorageDeclaration(value, RoutineGlobalStorageName(node), ir)
			If TGenericCTypes.ManagedReferenceType(value, ir) Then result :+ " = " + TGenericCTypes.DefaultValue(value, ir)
			result :+ ";~n"
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			result :+ EmitRoutineGlobalStorage(child, ir, diagnostics, seen)
		Next
		Return result
	End Function

	Function ClosureEnvironmentForCaptures:TCompilerGenericClosureEnvironmentIr(ownerMethod:TCompilerGenericMethodIr, captures:TCompilerGenericClosureCaptureIr[])
		If Not ownerMethod Then Return Null
		Local result:TCompilerGenericClosureEnvironmentIr = ownerMethod.closureEnvironment
		For Local capture:TCompilerGenericClosureCaptureIr = EachIn captures
			If Not capture.activationIdentity.length Then Continue
			Local candidate:TCompilerGenericClosureEnvironmentIr = TCompilerGenericClosureEnvironmentIr(ownerMethod.activationClosureEnvironments.ValueForKey(capture.activationIdentity))
			If candidate And (Not result Or EnvironmentDescendsFrom(candidate, result)) Then result = candidate
		Next
		Return result
	End Function
End Type
