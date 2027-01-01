' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"
Import "generic_c_types.bmx"

Type TGenericCIterators
	Function GenericNodeContainsYield:Int(node:TGenericTemplateNode)
		If Not node Then Return False
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return False
		If node.kind = TEMPLATE_NODE_YIELD Then Return True
		For Local child:TGenericTemplateNode = EachIn node.children
			If GenericNodeContainsYield(child) Then Return True
		Next
		Return False
	End Function

	Function AssignGenericIteratorResumeStates(node:TGenericTemplateNode, nextState:Int Var, states:Int[] Var)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return
		If node.kind = TEMPLATE_NODE_YIELD Then
			node.valueText = String(nextState)
			' Production bcc mis-emits a Var parameter used directly in an array
			' literal as a pointer element. Materialize its value first so bcc and
			' bcc2 generate the same Int array.
			Local resumeState:Int = nextState
			states :+ [resumeState]
			nextState :+ 1
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			AssignGenericIteratorResumeStates(child, nextState, states)
		Next
	End Function

	Function GenericNodeHasResumeState:Int(node:TGenericTemplateNode, resumeState:Int)
		If Not node Then Return False
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return False
		If node.kind = TEMPLATE_NODE_YIELD And Int(node.valueText) = resumeState Then Return True
		For Local child:TGenericTemplateNode = EachIn node.children
			If GenericNodeHasResumeState(child, resumeState) Then Return True
		Next
		Return False
	End Function

	Function GenericIteratorTryEntryLabel:String(node:TGenericTemplateNode)
		Return "bmx_iterator_" + GenericIteratorTryPrefix(node) + "_entry"
	End Function

	Function GenericIteratorTryCatchEntryLabel:String(node:TGenericTemplateNode)
		Return "bmx_iterator_" + GenericIteratorTryPrefix(node) + "_catch_entry"
	End Function

	Function GenericIteratorResumeTarget:String(node:TGenericTemplateNode, resumeState:Int)
		If Not node Then Return "bmx_iterator_resume_" + resumeState
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return "bmx_iterator_resume_" + resumeState
		If node.kind = TEMPLATE_NODE_YIELD And Int(node.valueText) = resumeState Then Return "bmx_iterator_resume_" + resumeState
		If node.kind = TEMPLATE_NODE_TRY Then
			Local body:TGenericTemplateNode = GenericTryProtectedBody(node)
			If GenericNodeHasResumeState(body, resumeState) Then
				If GenericTryRetained(node) Then
					If GenericTryFinallyBody(node) Then Return GenericIteratorTryEntryLabel(node)
					Return GenericIteratorTryCatchEntryLabel(node)
				End If
				Return GenericIteratorResumeTarget(body, resumeState)
			End If
			For Local child:TGenericTemplateNode = EachIn node.children
				If child And child.kind = TEMPLATE_NODE_BLOCK And child.valueText = "catch-clause" And child.children.length = 2 And GenericNodeHasResumeState(child.children[1], resumeState) Then
					If GenericTryRetained(node) And GenericTryFinallyBody(node) Then Return GenericIteratorTryEntryLabel(node)
					Return GenericIteratorResumeTarget(child.children[1], resumeState)
				End If
			Next
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			If GenericNodeHasResumeState(child, resumeState) Then Return GenericIteratorResumeTarget(child, resumeState)
		Next
		Return "bmx_iterator_resume_" + resumeState
	End Function

	Function EmitGenericIteratorResumeDispatch:String(node:TGenericTemplateNode, stateExpression:String, indent:String, forcedTarget:String = "")
		Local states:Int[]
		AssignGenericIteratorResumeStatesCopy(node, states)
		If Not states.length Then Return ""
		Local result:String = indent + "switch (" + stateExpression + ") {~n"
		For Local resumeState:Int = EachIn states
			Local target:String = forcedTarget
			If Not target.length Then target = GenericIteratorResumeTarget(node, resumeState)
			result :+ indent + "    case " + resumeState + ": "
			If target = "bmx_iterator_resume_" + resumeState Then result :+ stateExpression + " = -1; "
			result :+ "goto " + target + ";~n"
		Next
		Return result + indent + "    default: break;~n" + indent + "}~n"
	End Function

	Function AssignGenericIteratorResumeStatesCopy(node:TGenericTemplateNode, states:Int[] Var)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return
		If node.kind = TEMPLATE_NODE_YIELD Then states :+ [Int(node.valueText)]
		For Local child:TGenericTemplateNode = EachIn node.children
			AssignGenericIteratorResumeStatesCopy(child, states)
		Next
	End Function

	Function CollectGenericIteratorYields(node:TGenericTemplateNode, yields:TGenericTemplateNode[] Var)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return
		If node.kind = TEMPLATE_NODE_YIELD Then yields :+ [node]
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectGenericIteratorYields(child, yields)
		Next
	End Function

	Function CollectGenericIteratorLocals(node:TGenericTemplateNode, declarations:TGenericTemplateNode[] Var, seen:TMap)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return
		If node.kind = TEMPLATE_NODE_DECLARATION And Not TGenericSpecializationSupport.IsRoutineGlobal(node) Then
			Local key:String = GenericIteratorLocalFieldName(node)
			If Not seen.Contains(key) Then
				seen.Insert(key, node)
				declarations :+ [node]
			End If
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectGenericIteratorLocals(child, declarations, seen)
		Next
	End Function

	Function CollectGenericIteratorLoops(node:TGenericTemplateNode, loops:TGenericTemplateNode[] Var, seen:TMap)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return
		If node.kind = TEMPLATE_NODE_LOOP And GenericNodeContainsYield(node) Then
			If node.valueText = "eachin-array" Or node.valueText = "eachin-string" Or node.valueText = "eachin-static-array" Or node.valueText = "eachin-iterable" Or node.valueText = "eachin-iterator" Or node.valueText = "eachin-object-enumerator" Then
				Local key:String = node.identity
				If Not key.length Then key = TGenericCTypes.SourceIdentity(node)
				If Not seen.Contains(key) Then
					seen.Insert(key, node)
					loops :+ [node]
				End If
			End If
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectGenericIteratorLoops(child, loops, seen)
		Next
	End Function

	Function CollectGenericIteratorOwnedCleanups(node:TGenericTemplateNode, cleanups:TGenericTemplateNode[] Var, seen:TMap)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return
		Local retained:Int
		If node.kind = TEMPLATE_NODE_LOOP And GenericNodeContainsYield(node) Then
			retained = node.valueText = "eachin-iterable" Or node.valueText = "eachin-iterator" Or node.valueText = "eachin-object-enumerator"
		Else If node.kind = TEMPLATE_NODE_USING And node.children.length Then
			retained = GenericNodeContainsYield(node.children[node.children.length - 1])
		End If
		If retained Then
			Local key:String = node.kind + ":" + node.identity
			If Not seen.Contains(key) Then
				seen.Insert(key, node)
				cleanups :+ [node]
			End If
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectGenericIteratorOwnedCleanups(child, cleanups, seen)
		Next
	End Function

	Function GenericTryProtectedBody:TGenericTemplateNode(node:TGenericTemplateNode)
		If node And node.kind = TEMPLATE_NODE_TRY And node.children.length Then Return node.children[0]
		Return Null
	End Function

	Function GenericTryFinallyBody:TGenericTemplateNode(node:TGenericTemplateNode)
		If Not node Or node.kind <> TEMPLATE_NODE_TRY Then Return Null
		For Local child:TGenericTemplateNode = EachIn node.children
			If child And child.kind = TEMPLATE_NODE_BLOCK And child.valueText = "finally-body" And child.children.length = 1 Then Return child.children[0]
		Next
		Return Null
	End Function

	Function GenericTryRetained:Int(node:TGenericTemplateNode)
		If Not node Or node.kind <> TEMPLATE_NODE_TRY Then Return False
		If GenericNodeContainsYield(GenericTryProtectedBody(node)) Then Return True
		For Local child:TGenericTemplateNode = EachIn node.children
			If child And child.kind = TEMPLATE_NODE_BLOCK And child.valueText = "catch-clause" And child.children.length = 2 And GenericNodeContainsYield(child.children[1]) Then Return True
		Next
		Return False
	End Function

	Function CollectGenericIteratorRetainedTries(node:TGenericTemplateNode, tries:TGenericTemplateNode[] Var, seen:TMap)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return
		If node.kind = TEMPLATE_NODE_TRY And GenericTryRetained(node) Then
			Local key:String = node.identity
			If Not key.length Then key = TGenericCTypes.SourceIdentity(node)
			If Not seen.Contains(key) Then
				seen.Insert(key, node)
				tries :+ [node]
			End If
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectGenericIteratorRetainedTries(child, tries, seen)
		Next
	End Function

	Function GenericIteratorTryPrefix:String(node:TGenericTemplateNode)
		Local identity:String = node.identity
		If Not identity.length Then identity = TGenericCTypes.SourceIdentity(node)
		Return "try_" + TCompilerAbiNamer.Sanitize(identity)
	End Function

	Function GenericIteratorLoopFieldPrefix:String(node:TGenericTemplateNode)
		Local identity:String = node.identity
		If Not identity.length Then identity = TGenericCTypes.SourceIdentity(node)
		Return "loop_" + TCompilerAbiNamer.Sanitize(identity)
	End Function

	Function CollectGenericIteratorInterfaces(node:TGenericSpecializationNode, ownerIr:TCompilerGenericSpecializationIr, interfaces:TGenericSpecializationNode[] Var, seen:TMap, hasClose:Int Var, diagnostics:TCompilerDiagnostic[] Var)
		If Not node Or seen.Contains(node.key.CanonicalName()) Then Return
		Local interfaceIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(node, diagnostics)
		If Not interfaceIr Or Not interfaceIr.isInterface Then Return
		For Local parent:TGenericSpecializationNode = EachIn interfaceIr.inheritedInterfaces
			CollectGenericIteratorInterfaces(parent, ownerIr, interfaces, seen, hasClose, diagnostics)
		Next
		For Local runtimeInterface:TTemplateTypeReference = EachIn interfaceIr.inheritedRuntimeInterfaces
			If runtimeInterface.runtimeAbiName.ToLower() = "brl_blitz_icloseable" Then hasClose = True
		Next
		seen.Insert(node.key.CanonicalName(), node)
		interfaces :+ [node]
	End Function

	Function GenericIteratorClosureEnvironmentFieldName:String(environment:TCompilerGenericClosureEnvironmentIr)
		If Not environment Then Return "closure_environment"
		Return "closure_environment_" + TCompilerStableDigest.Sha256(environment.abiName)[..12]
	End Function

	Function GenericIteratorLocalFieldName:String(node:TGenericTemplateNode)
		If Not node Then Return "local_missing"
		Return "local_" + TCompilerAbiNamer.Sanitize(node.valueText) + "_" + TGenericCTypes.SourceIdentity(node)
	End Function
End Type
