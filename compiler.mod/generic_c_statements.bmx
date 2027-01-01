' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"
Import "generic_c_types.bmx"
Import "generic_c_closures.bmx"
Import "generic_c_declarations.bmx"
Import "generic_c_iterators.bmx"
Import "generic_c_debug.bmx"
Import "generic_c_expressions.bmx"

Type TGenericCStatements
	Function EmitRoutineGlobalInitialization:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		Local name:String = TGenericCClosures.RoutineGlobalStorageName(node)
		Local stepIndent:String = indent + "    "
		Local initialization:String
		If node.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
			If node.children.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericRoutineGlobalStaticArrayInitializerUnsupported(node.valueText))]
				Return ""
			End If
			initialization = EmitGenericStaticArrayInitialization(node.semanticType, name, ir, stepIndent)
		Else If node.children.length Then
			initialization = stepIndent + name + " = " + TGenericCExpressions.EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ";~n"
		Else If node.semanticType.kind = TEMPLATE_TYPE_CALLABLE Or node.semanticType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
			initialization = stepIndent + name + " = " + TGenericCTypes.DefaultValue(node.semanticType, ir) + ";~n"
		End If
		If Not initialization.length Then Return ""
		Local guard:String = name + "_initialized"
		Return indent + "static int " + guard + ";~n" + indent + "if (!" + guard + ") {~n" + stepIndent + guard + " = 1;~n" + initialization + indent + "}~n"
	End Function

	Function EmitBody:String(body:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not body Or body.kind <> TEMPLATE_NODE_BLOCK Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3023", TBccMessages.GenericSpecializationMethodBodyNotBoundTemplateBlock())]
			If TGenericCTypes.VoidType(ownerMethod.returnType) Then Return "    return;~n"
			Return "    return " + TGenericCTypes.DefaultValue(ownerMethod.returnType, ir) + ";~n"
		End If
		Local locals:TMap = New TMap
		Local arrayTemporaries:TMap = New TMap
		Local debugLocals:TGenericTemplateNode[]
		Local result:String = EmitGenericGdbLineDirective(ownerMethod.source, ir, "    ") + EmitArrayLiteralTemporaryDeclarations(body, arrayTemporaries, ir, "    ")
		Local picoRootLocals:TGenericTemplateNode[]
		If TGenericCTypes.EmbeddedTarget(ir) Then
			TGenericCDebug.CollectEmbeddedGenericRootLocals(body, picoRootLocals, New TMap, ir)
			For Local declaration:TGenericTemplateNode = EachIn picoRootLocals
				result :+ "    " + TGenericCTypes.CValueDeclaration(declaration.semanticType, TGenericCDebug.GenericLocalName(declaration, ir), ir) + " = " + TGenericCTypes.DefaultValue(declaration.semanticType, ir) + ";~n"
			Next
			result :+ TGenericCDebug.EmitEmbeddedGenericRootFrameSetup(ir, ownerMethod, picoRootLocals, locals, "    ", "", arrayTemporaries)
		End If
		result :+ TGenericCDebug.EmitGenericCoverageFunctionEntry(ir, ownerMethod, "    ")
		If ownerMethod.isClosureInvoke And ownerMethod.incomingClosureEnvironment Then
			For Local routineCapture:TCompilerGenericClosureCaptureIr = EachIn ownerMethod.closureCaptures
				Local capture:TCompilerGenericClosureCaptureIr = TGenericCClosures.ClosureCaptureForName(ownerMethod, routineCapture.name)
				If capture Then locals.Insert(capture.name.ToLower(), TGenericCClosures.ClosureCaptureExpression(ownerMethod, capture))
			Next
		End If
		If ownerMethod.closureEnvironment Then
			Local environment:TCompilerGenericClosureEnvironmentIr = ownerMethod.closureEnvironment
			result :+ "    struct " + environment.abiName + "_obj *" + environment.localName + " = " + environment.abiName + "_new();~n"
			If environment.parent Then result :+ "    " + environment.localName + "->" + environment.parentFieldName + " = environment;~n"
			For Local capture:TCompilerGenericClosureCaptureIr = EachIn environment.captures
				Local fieldExpression:String = TGenericCClosures.ClosureEnvironmentField(environment, capture)
				locals.Insert(capture.name.ToLower(), fieldExpression)
				If capture.isSelf Then
					If Not ownerMethod.receiverType Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericClosureSelfCaptureRequiresInstanceMethodReceiver())] Else result :+ "    " + fieldExpression + " = self;~n"
				Else If capture.isParameter Then
					result :+ "    " + fieldExpression + " = " + TCompilerAbiNamer.Sanitize(capture.name) + ";~n"
				End If
			Next
		End If
		result :+ TGenericCDebug.EmitGenericDebugFunctionScope(body, ir, ownerMethod, debugLocals, "    ", diagnostics)
		result :+ EmitSequentialBlock(body, ir, ownerMethod, diagnostics, locals, "    ")
		result :+ EmitGenericGdbGeneratedLineReset(ir, "    ")
		' BlitzMax value routines return the declared type's default when
		' control reaches End Method/Function. Retain that boundary when the
		' top-level body can fall through; relying on C fallthrough leaves a
		' managed value as undefined state. A final explicit Return/Throw needs
		' no redundant epilogue.
		If Not TGenericCTypes.VoidType(ownerMethod.returnType) And BodyRequiresImplicitReturn(body) Then
			result :+ TGenericCDebug.EmitGenericDebugLeave(ir, "    ") + TGenericCDebug.EmitEmbeddedGenericRootFrameLeave(ir, "    ") + "    return " + TGenericCTypes.DefaultValue(ownerMethod.returnType, ir) + ";~n"
		Else If TGenericCTypes.VoidType(ownerMethod.returnType) And BodyRequiresImplicitReturn(body) Then
			result :+ TGenericCDebug.EmitGenericDebugLeave(ir, "    ") + TGenericCDebug.EmitEmbeddedGenericRootFrameLeave(ir, "    ") + "    return;~n"
		Else If Not result.length Then
			result = "    return;~n"
		End If
		Return result
	End Function

	Function EmitArrayLiteralTemporaryDeclarations:String(node:TGenericTemplateNode, emitted:TMap, ir:TCompilerGenericSpecializationIr, indent:String)
		If Not node Then Return ""
		Local result:String
		If node.kind = TEMPLATE_NODE_ARRAY_LITERAL Then
			Local name:String = TGenericCDebug.ArrayLiteralTemporaryName(node)
			If Not emitted.Contains(name) Then
				If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "BMXEmbeddedArray *" + name + " = &bmx_embedded_empty_array;~n" Else result :+ indent + "BBARRAY " + name + " = &bbEmptyArray;~n"
				emitted.Insert(name, node)
			End If
		End If
		If TGenericCTypes.EmbeddedTarget(ir) And node.kind = TEMPLATE_NODE_OPERATOR And node.valueText = "+" And node.semanticType And node.semanticType.kind = TEMPLATE_TYPE_ARRAY And node.semanticType.rank = 1 Then
			Local concatName:String = TGenericCDebug.ArrayConcatTemporaryName(node)
			If Not emitted.Contains(concatName) Then
				result :+ indent + "BMXEmbeddedArray *" + concatName + " = &bmx_embedded_empty_array;~n"
				emitted.Insert(concatName, node)
			End If
		End If
		If (node.kind = TEMPLATE_NODE_ARRAY_SLICE Or node.kind = TEMPLATE_NODE_ARRAY_ELEMENT) And node.identity.StartsWith("materialized-receiver") Then
			Local receiverName:String = TGenericCDebug.ArrayReceiverTemporaryName(node)
			If Not emitted.Contains(receiverName) Then
				Local receiverType:TTemplateTypeReference
				If node.children.length Then receiverType = node.children[0].semanticType
				If TGenericCTypes.StringTemplateType(receiverType) Then
					If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "BMXEmbeddedString *" + receiverName + " = &bmx_embedded_empty_string;~n" Else result :+ indent + "BBSTRING " + receiverName + " = &bbEmptyString;~n"
				Else
					If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "BMXEmbeddedArray *" + receiverName + " = &bmx_embedded_empty_array;~n" Else result :+ indent + "BBARRAY " + receiverName + " = &bbEmptyArray;~n"
				End If
				emitted.Insert(receiverName, node)
			End If
		End If
		If node.kind = TEMPLATE_NODE_CALL And node.identity.Contains("materialized-receiver:") And node.children.length And node.children[0].semanticType Then
			Local callReceiverName:String = TGenericCDebug.CallReceiverTemporaryName(node)
			If Not emitted.Contains(callReceiverName) Then
				Local callReceiverType:String
				If TGenericCTypes.EmbeddedTarget(ir) Then callReceiverType = "void *" Else callReceiverType = TGenericCTypes.CType(node.children[0].semanticType, ir)
				If callReceiverType.length Then
					Local callReceiverDefault:String = TGenericCTypes.DefaultValue(node.children[0].semanticType, ir)
					If TGenericCTypes.EmbeddedTarget(ir) Then callReceiverDefault = "(void *)&bmx_embedded_null_object"
					result :+ indent + callReceiverType + " " + callReceiverName + " = " + callReceiverDefault + ";~n"
					emitted.Insert(callReceiverName, node)
				End If
			End If
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			result :+ EmitArrayLiteralTemporaryDeclarations(child, emitted, ir, indent)
		Next
		Return result
	End Function

	Function BodyRequiresImplicitReturn:Int(body:TGenericTemplateNode)
		If Not body Or Not body.children.length Then Return True
		Local last:TGenericTemplateNode = body.children[body.children.length - 1]
		Return last.kind <> TEMPLATE_NODE_RETURN And last.kind <> TEMPLATE_NODE_THROW
	End Function

	Function EmitSequentialBlock:String(body:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String, debugPath:String = "root")
		If Not body Or body.kind <> TEMPLATE_NODE_BLOCK Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3050", TBccMessages.GenericBranchBodyNotBoundTemplateBlock())]
			Return ""
		End If
		Local result:String
		Local coverageMarked:Int
		Local childIndex:Int
		For Local child:TGenericTemplateNode = EachIn body.children
			If child.kind <> TEMPLATE_NODE_BLOCK Then
				result :+ EmitGenericGdbLineDirective(child.source, ir, indent) + EmitGenericDebugStatement(child, ir, indent, debugPath + ":" + childIndex)
				If body.valueText <> "local-declarations" Or Not coverageMarked Then
					Local coverageProbe:String = TGenericCDebug.EmitGenericCoverageStatement(ir, child, indent)
					result :+ coverageProbe
					If coverageProbe.length Then coverageMarked = True
				End If
			End If
			Select child.kind
				Case TEMPLATE_NODE_BLOCK
					If child.valueText <> "local-declarations" And child.valueText <> "conditional-active" Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericSequentialBodyUnexpectedNestedBlock())]
						Continue
					End If
					' Multiple declarators share their surrounding lexical scope and
					' are emitted in source order, so a later initializer can use an
					' earlier declarator without introducing a synthetic C scope.
					result :+ EmitSequentialBlock(child, ir, ownerMethod, diagnostics, locals, indent, debugPath + ":" + childIndex)
				Case TEMPLATE_NODE_DECLARATION
					If TGenericSpecializationSupport.IsRoutineGlobal(child) Then
						result :+ EmitRoutineGlobalInitialization(child, ir, ownerMethod, diagnostics, locals, indent)
						Continue
					End If
					Local localType:String = TGenericCTypes.CType(child.semanticType, ir)
					Local localKey:String = child.valueText.ToLower()
					If Not localType.length Or (Not TCompilerGenericSpecializationLowerer.SupportedType(child.semanticType, ir) And Not TCompilerGenericSpecializationLowerer.SupportedStaticArrayType(child.semanticType, ir)) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericLocalValueAbiUnsupported(child.valueText))]
						Continue
					End If
					Local activeLocal:String
					If locals.Contains(localKey) Then activeLocal = String(locals.ValueForKey(localKey))
					If ownerMethod.isIteratorRoutine Then
						If Not activeLocal.length Then activeLocal = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(child)
						If child.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
							If child.children.length Then
								diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericLocalStaticArrayInitializerUnsupported(child.valueText))]
								Continue
							End If
							result :+ EmitGenericStaticArrayInitialization(child.semanticType, activeLocal, ir, indent)
							locals.Insert(localKey, activeLocal)
							Continue
						End If
						Local iteratorInitializer:String = TGenericCTypes.DefaultValue(child.semanticType, ir)
						If child.children.length = 1 Then iteratorInitializer = TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals)
						result :+ indent + activeLocal + " = " + iteratorInitializer + ";~n"
						locals.Insert(localKey, activeLocal)
						Continue
					End If
					If activeLocal.StartsWith("bmx_closure_environment_") Then
						Local loopInitializer:String = TGenericCTypes.DefaultValue(child.semanticType, ir)
						If child.children.length = 1 Then loopInitializer = TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals)
						result :+ indent + activeLocal + " = " + loopInitializer + ";~n"
						Continue
					End If
					Local capture:TCompilerGenericClosureCaptureIr = TGenericCClosures.ClosureCaptureForName(ownerMethod, child.valueText)
					If capture And ownerMethod.closureEnvironment And ownerMethod.closureEnvironment.capturesByName.ValueForKey(child.valueText.ToLower()) = capture And Not capture.isParameter Then
						Local initializer:String = TGenericCTypes.DefaultValue(child.semanticType, ir)
						If child.children.length = 1 Then initializer = TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals)
						result :+ indent + TGenericCClosures.ClosureCaptureExpression(ownerMethod, capture) + " = " + initializer + ";~n"
						Continue
					End If
					If TGenericCTypes.EmbeddedTarget(ir) And (TGenericCTypes.ManagedReferenceType(child.semanticType, ir) Or TGenericCTypes.EmbeddedGenericStructValueType(child.semanticType, ir)) And activeLocal = TGenericCDebug.GenericLocalName(child, ir) Then
						Local initializer:String = TGenericCTypes.DefaultValue(child.semanticType, ir)
						If child.children.length = 1 Then initializer = TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals)
						result :+ indent + activeLocal + " = " + initializer + ";~n"
						result :+ indent + "(void)" + activeLocal + ";~n"
						Continue
					End If
					If locals.Contains(localKey) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericDuplicateLocal(child.valueText))]
						Continue
					End If
					Local localName:String = TGenericCDebug.GenericLocalName(child, ir)
					If child.semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
						If child.children.length Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericLocalStaticArrayInitializerUnsupported(child.valueText))]
							Continue
						End If
						If Not ir.specialization.debugInstrumentation Then result :+ indent + TGenericCTypes.CStorageDeclaration(child.semanticType, localName, ir) + " = {0};~n"
						Local staticStruct:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(child.semanticType.elementType, ir)
						Local staticInitializer:String
						If staticStruct And staticStruct.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then
							staticInitializer = staticStruct.readableAbiName + "_New_ObjectNew()"
						Else If TGenericCTypes.ManagedReferenceType(child.semanticType.elementType, ir) Then
							staticInitializer = TGenericCTypes.DefaultValue(child.semanticType.elementType, ir)
						End If
						If staticInitializer.length Then
							Local staticIndex:String = localName + "_index"
							result :+ indent + "for (BBUINT " + staticIndex + " = 0; " + staticIndex + " < (BBUINT)" + child.semanticType.staticArrayLength + "; ++" + staticIndex + ") " + localName + "[" + staticIndex + "] = " + staticInitializer + ";~n"
						End If
						result :+ indent + "(void)" + localName + ";~n"
						locals.Insert(localKey, localName)
						Continue
					End If
					Local initializer:String = TGenericCTypes.DefaultValue(child.semanticType, ir)
					If child.children.length = 1 Then initializer = TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals)
					If ir.specialization.debugInstrumentation Then
						If child.children.length = 1 Then result :+ indent + localName + " = " + initializer + ";~n"
					Else
						result :+ indent + TGenericCTypes.CValueDeclaration(child.semanticType, localName, ir) + " = " + initializer + ";~n"
					End If
					result :+ indent + "(void)" + localName + ";~n"
					locals.Insert(localKey, localName)
				Case TEMPLATE_NODE_ASSIGNMENT
					If child.children.length <> 2 Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericSequentialAssignmentRequiresTargetAndValue())]
						Continue
					End If
					Local assignmentOperator:String = TGenericCTypes.CAssignmentOperator(child.valueText)
					If Not assignmentOperator.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericSequentialAssignmentHasNoCLowering(child.valueText))]
						Continue
					End If
					If child.valueText = ":+" And child.children[0].semanticType And child.children[1].semanticType And child.children[0].semanticType.kind = TEMPLATE_TYPE_ARRAY And child.children[1].semanticType.kind = TEMPLATE_TYPE_ARRAY Then
						Local targetType:TTemplateTypeReference = child.children[0].semanticType
						Local valueType:TTemplateTypeReference = child.children[1].semanticType
						If targetType.rank <> 1 Or targetType.CanonicalName() <> valueType.CanonicalName() Or Not TCompilerGenericSpecializationLowerer.SupportedManagedArrayType(targetType, ir) Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericArrayCompoundAssignmentOperandsIncompatible())]
							Continue
						End If
						If Not TGenericCTypes.StableArrayCompoundTarget(child.children[0]) Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericArrayCompoundAssignmentTargetUnsupported())]
							Continue
						End If
						Local elementEncoding:String = TGenericCTypes.ArrayElementEncoding(targetType.elementType, ir)
						If Not elementEncoding.length Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericArrayCompoundAssignmentElementEncodingMissing())]
							Continue
						End If
						Local targetExpression:String = TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals)
						Local valueExpression:String = TGenericCExpressions.EmitExpression(child.children[1], ir, ownerMethod, diagnostics, locals)
							If TGenericCTypes.EmbeddedTarget(ir) Then
								result :+ indent + targetExpression + " = bmx_embedded_array_concat(" + targetExpression + ", " + valueExpression + ");~n"
							Else
								result :+ indent + targetExpression + " = bbArrayConcat(~q" + elementEncoding + "~q, " + targetExpression + ", " + valueExpression + ");~n"
							End If
						Continue
					End If
					If child.valueText <> "=" And (Not TGenericSpecializationSupport.ScalarNumericType(child.children[0].semanticType) Or Not TGenericSpecializationSupport.ScalarNumericType(child.children[1].semanticType)) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3049", TBccMessages.GenericCompoundAssignmentRequiresNumericOperands(child.valueText))]
						Continue
					End If
					result :+ indent + TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals) + " " + assignmentOperator + " " + TGenericCExpressions.EmitExpression(child.children[1], ir, ownerMethod, diagnostics, locals) + ";~n"
				Case TEMPLATE_NODE_EXPRESSION_STATEMENT
					If child.children.length <> 1 Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3065", TBccMessages.GenericExpressionStatementRequiresRetainedExpression())]
						Continue
					End If
					result :+ indent + "(void)" + TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals) + ";~n"
				Case TEMPLATE_NODE_RETURN
					If ownerMethod.isIteratorRoutine Then
						Local iteratorCleanupEdges:TGenericTemplateNode
						If child.children.length And child.children[child.children.length - 1].kind = TEMPLATE_NODE_BLOCK And child.children[child.children.length - 1].valueText = "cleanup-edges" Then iteratorCleanupEdges = child.children[child.children.length - 1]
						If iteratorCleanupEdges Then result :+ EmitTemplateCleanupEdges(iteratorCleanupEdges, ir, ownerMethod, diagnostics, locals, indent)
						result :+ indent + ownerMethod.iteratorStateExpression + "->state = -1;~n"
						If ownerMethod.iteratorOwnsResources Then
							result :+ indent + "bbExLeave();~n"
							If ir.specialization.debugInstrumentation Then result :+ indent + "bbOnDebugPopExState();~n"
						End If
						result :+ indent + "return 0;~n"
						Continue
					End If
					Local cleanupEdges:TGenericTemplateNode
					If child.children.length And child.children[child.children.length - 1].kind = TEMPLATE_NODE_BLOCK And child.children[child.children.length - 1].valueText = "cleanup-edges" Then cleanupEdges = child.children[child.children.length - 1]
					Local hasReturnExpression:Int = child.children.length And child.children[0] <> cleanupEdges
					If cleanupEdges And hasReturnExpression Then
						Local returnName:String = "bmx_cleanup_return_" + TGenericCTypes.SourceIdentity(child)
						result :+ indent + TGenericCTypes.CValueDeclaration(ownerMethod.returnType, returnName, ir) + " = " + TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals) + ";~n"
						Local picoReturnRooted:Int
						If TGenericCTypes.EmbeddedTarget(ir) Then
							Local returnSlot:String = TGenericCDebug.EmbeddedGenericRootSlot(ownerMethod.returnType, "&" + returnName, ir)
							If returnSlot.length Then
								picoReturnRooted = True
								result :+ indent + "BMXEmbeddedRootSlot " + returnName + "_root_slot = " + returnSlot + ";~n"
								result :+ indent + "BMXEmbeddedRootFrame " + returnName + "_root_frame;~n"
								result :+ indent + "bmx_embedded_root_frame_enter(&" + returnName + "_root_frame, &" + returnName + "_root_slot, 1);~n"
							End If
						End If
						result :+ EmitTemplateCleanupEdges(cleanupEdges, ir, ownerMethod, diagnostics, locals, indent)
						result :+ TGenericCDebug.EmitGenericDebugLeave(ir, indent)
						If picoReturnRooted Then result :+ indent + "bmx_embedded_root_frame_leave(&" + returnName + "_root_frame);~n"
						result :+ TGenericCDebug.EmitEmbeddedGenericRootFrameLeave(ir, indent)
						result :+ indent + "return " + returnName + ";~n"
					Else If cleanupEdges Then
						result :+ EmitTemplateCleanupEdges(cleanupEdges, ir, ownerMethod, diagnostics, locals, indent)
						result :+ TGenericCDebug.EmitGenericDebugLeave(ir, indent)
						result :+ TGenericCDebug.EmitEmbeddedGenericRootFrameLeave(ir, indent)
						If TGenericCTypes.VoidType(ownerMethod.returnType) Then result :+ indent + "return;~n" Else result :+ indent + "return " + TGenericCTypes.DefaultValue(ownerMethod.returnType, ir) + ";~n"
					Else If hasReturnExpression Then
						If TGenericCTypes.EmbeddedTarget(ir) Then
							Local returnName:String = "bmx_embedded_generic_return_" + TGenericCTypes.SourceIdentity(child)
							result :+ indent + TGenericCTypes.CValueDeclaration(ownerMethod.returnType, returnName, ir) + " = " + TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals) + ";~n"
							result :+ TGenericCDebug.EmitEmbeddedGenericRootFrameLeave(ir, indent)
							result :+ indent + "return " + returnName + ";~n"
						Else If ir.specialization.debugInstrumentation Then
							Local returnName:String = "bmx_debug_return_" + TGenericCTypes.SourceIdentity(child)
							result :+ indent + TGenericCTypes.CValueDeclaration(ownerMethod.returnType, returnName, ir) + " = " + TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals) + ";~n"
							result :+ TGenericCDebug.EmitGenericDebugLeave(ir, indent)
							result :+ indent + "return " + returnName + ";~n"
						Else
							result :+ indent + "return " + TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals) + ";~n"
						End If
					Else If TGenericCTypes.VoidType(ownerMethod.returnType) Then
						result :+ TGenericCDebug.EmitGenericDebugLeave(ir, indent) + TGenericCDebug.EmitEmbeddedGenericRootFrameLeave(ir, indent) + indent + "return;~n"
					Else
						result :+ TGenericCDebug.EmitGenericDebugLeave(ir, indent) + TGenericCDebug.EmitEmbeddedGenericRootFrameLeave(ir, indent) + indent + "return " + TGenericCTypes.DefaultValue(ownerMethod.returnType, ir) + ";~n"
					End If
				Case TEMPLATE_NODE_THROW
					If child.children.length <> 1 Or Not TGenericCTypes.ManagedReferenceType(child.children[0].semanticType, ir) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3066", TBccMessages.GenericThrowRequiresClosedManagedObjectExpression())]
						Continue
					End If
					If TGenericCTypes.EmbeddedTarget(ir) Then
						Local thrownExpression:String = TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals)
						If TGenericCTypes.StringTemplateType(child.children[0].semanticType) Then
							result :+ indent + "bmx_embedded_exception_throw(bmx_embedded_exception_string(" + thrownExpression + "));~n"
						Else If child.children[0].semanticType.kind = TEMPLATE_TYPE_ARRAY Then
							result :+ indent + "bmx_embedded_exception_throw(bmx_embedded_exception_array(" + thrownExpression + "));~n"
						Else
							result :+ indent + "bmx_embedded_exception_throw(bmx_embedded_exception_object((BMXEmbeddedObject *)" + thrownExpression + "));~n"
						End If
					Else
						result :+ indent + "bbExThrow((BBObject *)" + TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals) + ");~n"
					End If
				Case TEMPLATE_NODE_YIELD
					If Not ownerMethod.isIteratorRoutine Or child.children.length < 1 Or child.children.length > 2 Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3085", TBccMessages.GenericYieldReachedOrdinarySpecializationEmission())]
						Continue
					End If
					result :+ indent + ownerMethod.iteratorStateExpression + "->current = " + TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals) + ";~n"
					result :+ indent + ownerMethod.iteratorStateExpression + "->state = " + child.valueText + ";~n"
					For Local frameIndex:Int = 0 Until Int(child.identity)
						result :+ indent + "bbExLeave();~n"
						If ir.specialization.debugInstrumentation Then result :+ indent + "bbOnDebugPopExState();~n"
					Next
					If ownerMethod.iteratorOwnsResources Then
						result :+ indent + "bbExLeave();~n"
						If ir.specialization.debugInstrumentation Then result :+ indent + "bbOnDebugPopExState();~n"
					End If
					result :+ indent + "return 1;~n"
					result :+ indent + "bmx_iterator_resume_" + child.valueText + ": ;~n"
				Case TEMPLATE_NODE_ASSERT
					If child.children.length < 1 Or child.children.length > 2 Or Not TGenericCExpressions.TruthTypeSupported(child.children[0].semanticType, ir) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3067", TBccMessages.GenericAssertRequiresClosedTruthCompatibleConditionOptionalStringMessage())]
						Continue
					End If
					If ir.specialization.configuration.buildMode.ToLower() = "debug" Then
						Local assertMessage:String
						If TGenericCTypes.EmbeddedTarget(ir) Then
							assertMessage = TGenericCTypes.EmitStringCodeUnits("65,115,115,101,114,116,32,102,97,105,108,101,100", ir)
						Else
							assertMessage = "bbStringFromCString(~qAssert failed~q)"
						End If
						If child.children.length = 2 Then
							If Not child.children[1].semanticType Or child.children[1].semanticType.kind <> TEMPLATE_TYPE_BUILTIN Or child.children[1].semanticType.symbolName.ToLower() <> "string" Then
								diagnostics :+ [TCompilerDiagnostic.Create("BMXC3067", TBccMessages.GenericAssertMessageRequiresClosedStringExpression())]
								Continue
							End If
							assertMessage = TGenericCExpressions.EmitExpression(child.children[1], ir, ownerMethod, diagnostics, locals)
						End If
						result :+ indent + "if (!" + TGenericCExpressions.EmitConditionExpression(child.children[0], ir, ownerMethod, diagnostics, locals) + ") {~n"
						result :+ indent + "    brl_blitz_RuntimeError(" + assertMessage + ");~n"
						result :+ indent + "}~n"
					End If
				Case TEMPLATE_NODE_RELEASE
					If child.children.length <> 1 Or Not TGenericCTypes.ScalarIntegralType(child.children[0].semanticType) Or (child.children[0].kind <> TEMPLATE_NODE_NAME And child.children[0].kind <> TEMPLATE_NODE_MEMBER And child.children[0].kind <> TEMPLATE_NODE_ARRAY_ELEMENT) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3077", TBccMessages.GenericReleaseRequiresRetainedAddressableIntegerExpression())]
						Continue
					End If
					result :+ indent + "bbHandleRelease((size_t)(" + TGenericCExpressions.EmitExpression(child.children[0], ir, ownerMethod, diagnostics, locals) + "));~n"
				Case TEMPLATE_NODE_BRANCH
					result :+ EmitBranch(child, ir, ownerMethod, diagnostics, locals, indent)
				Case TEMPLATE_NODE_LOOP
					result :+ EmitLoop(child, ir, ownerMethod, diagnostics, locals, indent)
				Case TEMPLATE_NODE_SELECT
					result :+ EmitSelect(child, ir, ownerMethod, diagnostics, locals, indent)
				Case TEMPLATE_NODE_TRY
					result :+ EmitTemplateTryFinally(child, ir, ownerMethod, diagnostics, locals, indent)
				Case TEMPLATE_NODE_USING
					result :+ EmitTemplateUsing(child, ir, ownerMethod, diagnostics, locals, indent)
				Case TEMPLATE_NODE_DATA
					result :+ EmitTemplateDataStatement(child, ir, ownerMethod, diagnostics, locals, indent)
				Case TEMPLATE_NODE_LOOP_CONTROL
					If child.valueText <> "exit" And child.valueText <> "continue" Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3053", TBccMessages.GenericLoopControlKindUnsupported(child.valueText))]
					Else If Not child.identity.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3053", TBccMessages.GenericCanonicalLoopTarget(child.valueText))]
					Else
						If child.children.length = 1 Then result :+ EmitTemplateCleanupEdges(child.children[0], ir, ownerMethod, diagnostics, locals, indent)
						result :+ indent + "goto " + LoopControlLabel(child.identity, child.valueText) + ";~n"
					End If
				Default
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3024", TBccMessages.GenericSpecializationMethodContainsUnsupportedBoundNodeKind(child.kind))]
			End Select
			childIndex :+ 1
		Next
		Return result
	End Function

	Function EmitTemplateDataStatement:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		If Not node Then Return ""
		Local prefix:String = ir.specialization.readableAbiName + "_data"
		Select node.identity
			Case "define"
				Return ""
			Case "restore"
				Local itemIndex:Int = TGenericCDebug.GenericDataDefinitionIndex(ir, node.valueText)
				If itemIndex < 0 Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericRestoredataTargetOutsideCanonicalSpecializationDataSection())]
					Return ""
				End If
				Return indent + prefix + "_ensure();~n" + indent + prefix + "_offset = &" + prefix + "_items[" + itemIndex + "];~n"
			Case "read"
				Local result:String = indent + prefix + "_ensure();~n"
				For Local target:TGenericTemplateNode = EachIn node.children
					If Not target Or target.kind <> TEMPLATE_NODE_BLOCK Or target.children.length <> 1 Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericReaddataTargetInvalidCanonicalRecord())]
						Continue
					End If
					Local conversionName:String = TemplateDataReadConversion(Int(target.valueText))
					If Not conversionName.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericReaddataTargetUnsupportedConversion())]
						Continue
					End If
					result :+ indent + "if ((BBSIZET)(" + prefix + "_offset - " + prefix + "_items) >= " + prefix + "_count) brl_blitz_OutOfDataError();~n"
					result :+ indent + TGenericCExpressions.EmitExpression(target.children[0], ir, ownerMethod, diagnostics, locals) + " = " + conversionName + "(" + prefix + "_offset++);~n"
				Next
				Return result
		End Select
		diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericDataNodeUnknownOperation(node.identity))]
		Return ""
	End Function

	Function TemplateDataReadConversion:String(kind:Int)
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
		Return ""
	End Function

	Function EmitGenericStaticArrayInitialization:String(value:TTemplateTypeReference, target:String, ir:TCompilerGenericSpecializationIr, indent:String)
		If Not value Or value.kind <> TEMPLATE_TYPE_STATIC_ARRAY Or Not value.elementType Or value.staticArrayLength <= 0 Then Return ""
		Local initializer:String = TGenericCTypes.DefaultValue(value.elementType, ir)
		Local staticStruct:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value.elementType, ir)
		If staticStruct And staticStruct.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then initializer = staticStruct.readableAbiName + "_New_ObjectNew()"
		Local indexName:String = "bmx_static_array_index_" + TCompilerStableDigest.Sha256(target)[..12]
		Return indent + "for (BBUINT " + indexName + " = 0; " + indexName + " < (BBUINT)" + value.staticArrayLength + "; ++" + indexName + ") " + target + "[" + indexName + "] = " + initializer + ";~n"
	End Function

	Function EmitGenericDebugStatement:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, indent:String, statementIdentity:String = "")
		If Not ir Or Not ir.specialization Or Not ir.specialization.debugInstrumentation Or Not node Or Not node.source Then Return ""
		Local source:TTemplateSourceLocation = node.source
		If Not source.path.length Or source.line <= 0 Then Return ""
		Local normalizedPath:String = source.path.Replace("\", "/")
		Local sourceId:ULong = GenericDebugSourceHash(normalizedPath)
		Local identity:String = normalizedPath.ToLower() + ":" + source.start + ":" + source.length + ":" + source.line + ":" + source.column + ":" + node.kind + ":" + node.identity + ":" + statementIdentity
		Local name:String = "bmx_generic_debug_stm_" + TCompilerStableDigest.Sha256(identity)[..16]
		Return indent + "BBDebugStm " + name + " = { " + sourceId + "ULL, " + source.line + ", " + source.column + " };~n" + indent + "bbOnDebugEnterStm(&" + name + ");~n"
	End Function

	Function EmitGenericGdbLineDirective:String(source:TTemplateSourceLocation, ir:TCompilerGenericSpecializationIr, indent:String)
		If Not ir Or Not ir.specialization Or Not ir.specialization.configuration Or Not ir.specialization.configuration.gdbDebug Or Not source Or Not source.path.length Or source.line <= 0 Then Return ""
		Return indent + "#line " + source.line + " " + TGenericCTypes.CQuoted(source.path.Replace("\", "/")) + "~n"
	End Function

	Function EmitGenericGdbGeneratedLineReset:String(ir:TCompilerGenericSpecializationIr, indent:String = "")
		If Not ir Or Not ir.specialization Or Not ir.specialization.configuration Or Not ir.specialization.configuration.gdbDebug Then Return ""
		Return indent + "#line 1 ~q<bcc-generated>~q~n"
	End Function

	Function GenericDebugSourceHash:ULong(path:String)
		Local hash:ULong = $cbf29ce484222325:ULong
		For Local index:Int = 0 Until path.length
			hash :~ ULong(path[index])
			hash :* 1099511628211:ULong
		Next
		If hash = 0 Then hash = 1
		Return hash
	End Function

	Function EmitTemplateCleanupEdges:String(edges:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		If Not edges Or edges.kind <> TEMPLATE_NODE_BLOCK Or edges.valueText <> "cleanup-edges" Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3072", TBccMessages.GenericCleanupTransferCanonicalCleanupEdgeRecord())]
			Return ""
		End If
		Local result:String
		For Local cleanupStep:TGenericTemplateNode = EachIn edges.children
			Local retainedIteratorCleanup:Int = ownerMethod And ownerMethod.isIteratorRoutine And cleanupStep And cleanupStep.kind = TEMPLATE_NODE_BLOCK And ownerMethod.iteratorRetainedCleanupIdentities.Contains(cleanupStep.identity)
			Local picoIteratorCleanup:Int = TGenericCTypes.EmbeddedTarget(ir) And cleanupStep And cleanupStep.kind = TEMPLATE_NODE_BLOCK And cleanupStep.valueText = "cleanup-iterator"
			If Not retainedIteratorCleanup And Not picoIteratorCleanup Then
				If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "bmx_embedded_exception_leave();~n" Else result :+ indent + "bbExLeave();~n"
				If ir.specialization.debugInstrumentation Then result :+ indent + "bbOnDebugPopExState();~n"
			End If
			If cleanupStep And cleanupStep.kind = TEMPLATE_NODE_BLOCK And cleanupStep.valueText = "cleanup-finally" And cleanupStep.children.length = 1 Then
				result :+ EmitSequentialBlock(cleanupStep.children[0], ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent)
				If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "bmx_embedded_root_frame_leave(&bmx_try_" + TemplateTryCleanupIdentity(cleanupStep) + "_exception_root_frame);~n"
			Else If cleanupStep And cleanupStep.kind = TEMPLATE_NODE_BLOCK And cleanupStep.valueText = "cleanup-try" Then
				' The exception frame has no language-level body, but it must be
				' left before a Return/Exit/Continue crosses the protected region.
				If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "bmx_embedded_root_frame_leave(&bmx_try_" + TemplateTryCleanupIdentity(cleanupStep) + "_exception_root_frame);~n"
			Else If cleanupStep And cleanupStep.kind = TEMPLATE_NODE_BLOCK And cleanupStep.valueText = "cleanup-using" Then
				result :+ EmitTemplateUsingCleanup(cleanupStep.children, ir, ownerMethod, diagnostics, locals, indent, retainedIteratorCleanup)
				If TGenericCTypes.EmbeddedTarget(ir) And Not retainedIteratorCleanup Then result :+ indent + "bmx_embedded_root_frame_leave(&bmx_" + TCompilerAbiNamer.Sanitize(cleanupStep.identity) + "_exception_root_frame);~n"
			Else If cleanupStep And cleanupStep.kind = TEMPLATE_NODE_BLOCK And cleanupStep.valueText = "cleanup-iterator" And cleanupStep.identity.length Then
				Local closeableName:String = "bmx_" + TCompilerAbiNamer.Sanitize(cleanupStep.identity) + "_closeable"
				If retainedIteratorCleanup Then closeableName = ownerMethod.iteratorStateExpression + "->loop_" + TCompilerAbiNamer.Sanitize(cleanupStep.identity) + "_closeable"
				result :+ EmitGenericIteratorCleanup(closeableName, ir, indent, retainedIteratorCleanup)
			Else
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3072", TBccMessages.GenericCleanupTransferContainsUnsupportedCleanupRecord())]
			End If
		Next
		Return result
	End Function

	Function TemplateTryCleanupIdentity:String(cleanupStep:TGenericTemplateNode)
		If Not cleanupStep Then Return "0"
		Return TGenericCTypes.SourceIdentity(cleanupStep).Trim()
	End Function

	Function EmitGenericIteratorCloseCleanupEdges:String(edges:TGenericTemplateNode, index:Int, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		If Not edges Or edges.kind <> TEMPLATE_NODE_BLOCK Or edges.valueText <> "cleanup-edges" Then Return ""
		While index < edges.children.length
			Local candidate:TGenericTemplateNode = edges.children[index]
			If candidate And candidate.kind = TEMPLATE_NODE_BLOCK And candidate.valueText <> "cleanup-try" Then Exit
			index :+ 1
		Wend
		If index >= edges.children.length Then Return ""
		Local cleanupStep:TGenericTemplateNode = edges.children[index]
		Local cleanupId:String = TCompilerAbiNamer.Sanitize(TGenericCTypes.SourceIdentity(cleanupStep) + "_" + index)
		Local exceptionName:String = "bmx_iterator_close_exception_" + cleanupId
		Local failedName:String = "bmx_iterator_close_failed_" + cleanupId
		Local result:String = indent + "{~n"
		Local stepIndent:String = indent + "    "
		result :+ stepIndent + "BBOBJECT " + exceptionName + " = (BBOBJECT)&bbNullObject;~n"
		result :+ stepIndent + "BBINT " + failedName + " = 0;~n"
		result :+ stepIndent + "bbExTry {~n"
		result :+ stepIndent + "case 0: {~n"
		If ir.specialization.debugInstrumentation Then result :+ stepIndent + "    bbOnDebugPushExState();~n"
		If cleanupStep.valueText = "cleanup-finally" And cleanupStep.children.length = 1 Then
			result :+ EmitSequentialBlock(cleanupStep.children[0], ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), stepIndent + "    ")
		Else If cleanupStep.valueText = "cleanup-using" Then
			Local cleanupLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			For Local resource:TGenericTemplateNode = EachIn cleanupStep.children
				If resource And resource.children.length Then
					Local declaration:TGenericTemplateNode = resource.children[0]
					cleanupLocals.Insert(declaration.valueText.ToLower(), ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(declaration))
				End If
			Next
			result :+ EmitTemplateUsingCleanup(cleanupStep.children, ir, ownerMethod, diagnostics, cleanupLocals, stepIndent + "    ", True)
		Else If cleanupStep.valueText = "cleanup-iterator" And cleanupStep.identity.length Then
			result :+ EmitGenericIteratorCleanup(ownerMethod.iteratorStateExpression + "->loop_" + TCompilerAbiNamer.Sanitize(cleanupStep.identity) + "_closeable", ir, stepIndent + "    ", True)
		End If
		result :+ stepIndent + "    bbExLeave();~n"
		If ir.specialization.debugInstrumentation Then result :+ stepIndent + "    bbOnDebugPopExState();~n"
		result :+ stepIndent + "} break;~n"
		result :+ stepIndent + "case 1: {~n"
		If ir.specialization.debugInstrumentation Then result :+ stepIndent + "    bbOnDebugPopExState();~n"
		result :+ stepIndent + "    " + exceptionName + " = bbExCatch(); " + failedName + " = 1;~n"
		result :+ stepIndent + "} break;~n"
		result :+ stepIndent + "}~n"
		result :+ EmitGenericIteratorCloseCleanupEdges(edges, index + 1, ir, ownerMethod, diagnostics, locals, stepIndent)
		result :+ stepIndent + "if (" + failedName + ") bbExThrow((BBObject *)" + exceptionName + ");~n"
		Return result + indent + "}~n"
	End Function

	Function EmitGenericIteratorOwnedCleanup:String(cleanups:TGenericTemplateNode[], ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		Local result:String
		For Local index:Int = cleanups.length - 1 To 0 Step -1
			Local cleanup:TGenericTemplateNode = cleanups[index]
			If cleanup.kind = TEMPLATE_NODE_LOOP Then
				result :+ EmitGenericIteratorCleanup(ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLoopFieldPrefix(cleanup) + "_closeable", ir, indent, True)
			Else If cleanup.kind = TEMPLATE_NODE_USING And cleanup.children.length Then
				Local resources:TGenericTemplateNode[] = cleanup.children[..cleanup.children.length - 1]
				Local cleanupLocals:TMap = TGenericCExpressions.CloneLocals(locals)
				For Local resource:TGenericTemplateNode = EachIn resources
					If Not resource Or resource.children.length < 1 Then Continue
					Local declaration:TGenericTemplateNode = resource.children[0]
					cleanupLocals.Insert(declaration.valueText.ToLower(), ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(declaration))
				Next
				result :+ EmitTemplateUsingCleanup(resources, ir, ownerMethod, diagnostics, cleanupLocals, indent, True)
			End If
		Next
		Return result
	End Function

	Function EmitGenericIteratorCleanup:String(closeableName:String, ir:TCompilerGenericSpecializationIr, indent:String, clearResource:Int = False)
		If TGenericCTypes.EmbeddedTarget(ir) Then
			Local frameName:String = closeableName + "_cleanup_frame"
			Local result:String = indent + "if ((void *)" + closeableName + " != (void *)&bmx_embedded_null_object) {~n"
			result :+ indent + "    BMXEmbeddedExceptionFrame " + frameName + ";~n"
			result :+ indent + "    bmx_embedded_exception_enter(&" + frameName + ");~n"
			result :+ indent + "    switch (setjmp(" + frameName + ".buffer)) {~n"
			result :+ indent + "    case 0: {~n"
			result :+ indent + "        ((void (*)(BMXEmbeddedObject *))bmx_embedded_interface_methods((void *)" + closeableName + ", &" + closeableName + "_descriptor, 1)[0])((BMXEmbeddedObject *)" + closeableName + ");~n"
			result :+ indent + "        bmx_embedded_exception_leave();~n"
			result :+ indent + "    } break;~n"
			result :+ indent + "    case 1: { (void)bmx_embedded_exception_catch(); } break;~n"
			result :+ indent + "    }~n"
			result :+ indent + "}~n"
			If clearResource Then result :+ indent + closeableName + " = (BMXEmbeddedObject *)&bmx_embedded_null_object;~n"
			Return result
		End If
		Local result:String = indent + "if ((BBOBJECT)" + closeableName + " != (BBOBJECT)&bbNullObject) {~n"
		result :+ indent + "    bbExTry {~n"
		result :+ indent + "    case 0: {~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPushExState();~n"
		result :+ indent + "        ((struct BCC2_GenericCloseableIteratorMethods *)bbObjectInterface((BBOBJECT)" + closeableName + ", (BBInterface *)&brl_blitz_ICloseable_ifc))->m_Close((BBOBJECT)" + closeableName + ");~n"
		result :+ indent + "        bbExLeave();~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {"
		If ir.specialization.debugInstrumentation Then result :+ " bbOnDebugPopExState();"
		result :+ " (void)bbExCatch(); } break;~n"
		result :+ indent + "    }~n"
		result :+ indent + "}~n"
		If clearResource Then result :+ indent + closeableName + " = (BBOBJECT)&bbNullObject;~n"
		Return result
	End Function

	Function EmitTemplateTryFinally:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		If Not node Or Not node.children.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3072", TBccMessages.GenericTryRequiresProtectedBody())]
			Return ""
		End If
		Local catches:TGenericTemplateNode[]
		Local finallyBody:TGenericTemplateNode
		For Local index:Int = 1 Until node.children.length
			Local child:TGenericTemplateNode = node.children[index]
			If child And child.kind = TEMPLATE_NODE_BLOCK And child.valueText = "catch-clause" Then catches :+ [child]
			If child And child.kind = TEMPLATE_NODE_BLOCK And child.valueText = "finally-body" And child.children.length = 1 Then finallyBody = child.children[0]
		Next
		' Format 20 represented Try/Finally as [protected, finally] before
		' Catch routing introduced the explicit wrapper record in format 21.
		If node.valueText = "finally" And Not finallyBody And node.children.length = 2 Then finallyBody = node.children[1]
		If TGenericCIterators.GenericNodeContainsYield(finallyBody) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC1252", TBccMessages.IrLoweringYieldInsideFinallyUnsupported())]
			Return ""
		End If
		If node.valueText = "catch" Then Return EmitTemplateTryCatch(node.children[0], catches, ir, ownerMethod, diagnostics, locals, indent, TGenericCTypes.SourceIdentity(node), node)
		If node.valueText <> "finally" And node.valueText <> "catch-finally" Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3072", TBccMessages.GenericTryUnknownRoutingIdentity(node.valueText))]
			Return ""
		End If
		If Not finallyBody Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3072", TBccMessages.GenericTryFinallyFinallyBodyRecord())]
			Return ""
		End If
		If ownerMethod And ownerMethod.isIteratorRoutine And TGenericCIterators.GenericTryRetained(node) Then Return EmitGenericIteratorTryFinally(node, catches, finallyBody, ir, ownerMethod, diagnostics, locals, indent)
		Local tryName:String = "bmx_try_" + TGenericCTypes.SourceIdentity(node)
		Local exceptionName:String = tryName + "_exception"
		Local failedName:String = tryName + "_failed"
		Local result:String = indent + "{~n"
		If TGenericCTypes.EmbeddedTarget(ir) Then
			result :+ indent + "    BMXEmbeddedException " + exceptionName + " = {0};~n"
			result :+ indent + "    BMXEmbeddedRootSlot " + exceptionName + "_root_slot = { (void *)&" + exceptionName + ", BMX_EMBEDDED_ROOT_EXCEPTION, 0 };~n"
			result :+ indent + "    BMXEmbeddedRootFrame " + tryName + "_exception_root_frame;~n"
			result :+ indent + "    bmx_embedded_root_frame_enter(&" + tryName + "_exception_root_frame, &" + exceptionName + "_root_slot, 1);~n"
			result :+ indent + "    BMXEmbeddedExceptionFrame " + tryName + "_frame;~n"
			result :+ indent + "    int32_t " + failedName + " = 0;~n"
			result :+ indent + "    bmx_embedded_exception_enter(&" + tryName + "_frame);~n"
			result :+ indent + "    switch (setjmp(" + tryName + "_frame.buffer)) {~n"
		Else
			result :+ indent + "    BBOBJECT " + exceptionName + " = (BBOBJECT)&bbNullObject;~n"
			result :+ indent + "    BBINT " + failedName + " = 0;~n"
			result :+ indent + "    bbExTry {~n"
		End If
		result :+ indent + "    case 0: {~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPushExState();~n"
		If catches.length Then
			result :+ EmitTemplateTryCatch(node.children[0], catches, ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "        ", TGenericCTypes.SourceIdentity(node) + "_catch", node)
		Else
			result :+ EmitSequentialBlock(node.children[0], ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "        ")
		End If
		If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "        bmx_embedded_exception_leave();~n" Else result :+ indent + "        bbExLeave();~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
		If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "        " + exceptionName + " = bmx_embedded_exception_catch();~n" Else result :+ indent + "        " + exceptionName + " = bbExCatch();~n"
		result :+ indent + "        " + failedName + " = 1;~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    }~n"
		result :+ EmitSequentialBlock(finallyBody, ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "    ")
		If TGenericCTypes.EmbeddedTarget(ir) Then
			result :+ indent + "    if (" + failedName + ") { bmx_embedded_root_frame_leave(&" + tryName + "_exception_root_frame); bmx_embedded_exception_throw(" + exceptionName + "); }~n"
			result :+ indent + "    bmx_embedded_root_frame_leave(&" + tryName + "_exception_root_frame);~n"
		Else
			result :+ indent + "    if (" + failedName + ") bbExThrow((BBObject *)" + exceptionName + ");~n"
		End If
		Return result + indent + "}~n"
	End Function

	Function EmitTemplateTryCatch:String(body:TGenericTemplateNode, catches:TGenericTemplateNode[], ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String, identity:String, tryNode:TGenericTemplateNode = Null)
		If Not body Or Not catches.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3072", TBccMessages.GenericTryCatchRequiresProtectedBodyCatchClauses())]
			Return ""
		End If
		If ownerMethod And ownerMethod.isIteratorRoutine And tryNode And TGenericCIterators.GenericTryRetained(tryNode) Then Return EmitGenericIteratorTryCatch(body, catches, ir, ownerMethod, diagnostics, locals, indent, identity, tryNode)
		Local tryName:String = "bmx_try_" + identity.Trim()
		Local exceptionName:String = tryName + "_exception"
		Local caughtName:String = tryName + "_caught"
		Local result:String = indent + "{~n"
		If TGenericCTypes.EmbeddedTarget(ir) Then
			result :+ indent + "    BMXEmbeddedException " + exceptionName + " = {0};~n"
			result :+ indent + "    int32_t " + caughtName + " = 0;~n"
			result :+ indent + "    BMXEmbeddedRootSlot " + exceptionName + "_root_slot = { (void *)&" + exceptionName + ", BMX_EMBEDDED_ROOT_EXCEPTION, 0 };~n"
			result :+ indent + "    BMXEmbeddedRootFrame " + tryName + "_exception_root_frame;~n"
			result :+ indent + "    bmx_embedded_root_frame_enter(&" + tryName + "_exception_root_frame, &" + exceptionName + "_root_slot, 1);~n"
			result :+ indent + "    BMXEmbeddedExceptionFrame " + tryName + "_frame;~n"
			result :+ indent + "    bmx_embedded_exception_enter(&" + tryName + "_frame);~n"
			result :+ indent + "    switch (setjmp(" + tryName + "_frame.buffer)) {~n"
		Else
			result :+ indent + "    BBOBJECT " + exceptionName + ";~n"
			result :+ indent + "    bbExTry {~n"
		End If
		result :+ indent + "    case 0: {~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPushExState();~n"
		result :+ EmitSequentialBlock(body, ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "        ")
		If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "        bmx_embedded_exception_leave();~n" Else result :+ indent + "        bbExLeave();~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
		If TGenericCTypes.EmbeddedTarget(ir) Then
			result :+ indent + "        " + exceptionName + " = bmx_embedded_exception_catch();~n"
			result :+ indent + "        " + caughtName + " = 1;~n"
			result :+ indent + "        bmx_embedded_root_frame_leave(&" + tryName + "_exception_root_frame);~n"
		Else
			result :+ indent + "        " + exceptionName + " = bbExCatch();~n"
		End If
		For Local index:Int = 0 Until catches.length
			Local catchNode:TGenericTemplateNode = catches[index]
			If Not catchNode Or catchNode.children.length <> 2 Or catchNode.children[0].kind <> TEMPLATE_NODE_DECLARATION Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3072", TBccMessages.GenericCatchClauseInvalidCanonicalRecord())]
				Continue
			End If
			Local declaration:TGenericTemplateNode = catchNode.children[0]
			If index Then result :+ " else " Else result :+ indent + "        "
			result :+ "if (" + TemplateCatchCondition(declaration.semanticType, exceptionName, ir, diagnostics) + ") {~n"
			Local catchLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			Local catchName:String = TGenericCDebug.GenericLocalName(declaration, ir)
			If TGenericCTypes.EmbeddedTarget(ir) Or ir.specialization.debugInstrumentation Then
				If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "            " + catchName + " = (" + TGenericCTypes.CType(declaration.semanticType, ir) + ")" + exceptionName + ".value;~n" Else result :+ indent + "            " + catchName + " = (" + TGenericCTypes.CType(declaration.semanticType, ir) + ")" + exceptionName + ";~n"
			Else
				result :+ indent + "            " + TGenericCTypes.CValueDeclaration(declaration.semanticType, catchName, ir) + " = (" + TGenericCTypes.CType(declaration.semanticType, ir) + ")" + exceptionName + ";~n"
			End If
			result :+ indent + "            (void)" + catchName + ";~n"
			catchLocals.Insert(declaration.valueText.ToLower(), catchName)
			result :+ PrepareActivationClosureEnvironment(TGenericCClosures.ClosureActivationIdentity(catchNode), ownerMethod, catchLocals, declaration, catchName, indent + "            ")
			result :+ EmitSequentialBlock(catchNode.children[1], ir, ownerMethod, diagnostics, catchLocals, indent + "            ")
			result :+ indent + "        }"
		Next
		result :+ " else {~n"
		If TGenericCTypes.EmbeddedTarget(ir) Then
			result :+ indent + "            bmx_embedded_exception_throw(" + exceptionName + ");~n"
		Else
			result :+ indent + "            bbExThrow((BBObject *)" + exceptionName + ");~n"
		End If
		result :+ indent + "        }~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    }~n"
		If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "    if (!" + caughtName + ") bmx_embedded_root_frame_leave(&" + tryName + "_exception_root_frame);~n"
		Return result + indent + "}~n"
	End Function

	Function EmitGenericIteratorTryFinally:String(node:TGenericTemplateNode, catches:TGenericTemplateNode[], finallyBody:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		Local prefix:String = TGenericCIterators.GenericIteratorTryPrefix(node)
		Local stateExpression:String = ownerMethod.iteratorStateExpression + "->state"
		Local exceptionExpression:String = ownerMethod.iteratorStateExpression + "->" + prefix + "_exception"
		Local failedExpression:String = ownerMethod.iteratorStateExpression + "->" + prefix + "_failed"
		Local pendingName:String = "bmx_" + prefix + "_pending"
		Local result:String = indent + TGenericCIterators.GenericIteratorTryEntryLabel(node) + ": ;~n"
		result :+ indent + "{~n"
		result :+ indent + "    if (" + stateExpression + " < 0) { " + exceptionExpression + " = (BBOBJECT)&bbNullObject; " + failedExpression + " = 0; }~n"
		result :+ indent + "    bbExTry {~n"
		result :+ indent + "    case 0: {~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPushExState();~n"
		For Local catchNode:TGenericTemplateNode = EachIn catches
			If catchNode And catchNode.children.length = 2 Then result :+ TGenericCIterators.EmitGenericIteratorResumeDispatch(catchNode.children[1], stateExpression, indent + "        ")
		Next
		If catches.length Then
			result :+ TGenericCIterators.EmitGenericIteratorResumeDispatch(node.children[0], stateExpression, indent + "        ", TGenericCIterators.GenericIteratorTryCatchEntryLabel(node))
			result :+ EmitGenericIteratorTryCatch(node.children[0], catches, ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "        ", TGenericCTypes.SourceIdentity(node) + "_catch", node)
		Else
			result :+ TGenericCIterators.EmitGenericIteratorResumeDispatch(node.children[0], stateExpression, indent + "        ")
			result :+ EmitSequentialBlock(node.children[0], ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "        ")
		End If
		result :+ indent + "        bbExLeave();~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "        " + exceptionExpression + " = bbExCatch();~n"
		result :+ indent + "        " + failedExpression + " = 1;~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    }~n"
		result :+ EmitSequentialBlock(finallyBody, ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "    ")
		result :+ indent + "    if (" + failedExpression + ") {~n"
		result :+ indent + "        BBOBJECT " + pendingName + " = " + exceptionExpression + ";~n"
		result :+ indent + "        " + exceptionExpression + " = (BBOBJECT)&bbNullObject; " + failedExpression + " = 0;~n"
		result :+ indent + "        bbExThrow((BBObject *)" + pendingName + ");~n"
		result :+ indent + "    }~n"
		result :+ indent + "    " + exceptionExpression + " = (BBOBJECT)&bbNullObject; " + failedExpression + " = 0;~n"
		Return result + indent + "}~n"
	End Function

	Function EmitGenericIteratorTryCatch:String(body:TGenericTemplateNode, catches:TGenericTemplateNode[], ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String, identity:String, tryNode:TGenericTemplateNode)
		Local stateExpression:String = ownerMethod.iteratorStateExpression + "->state"
		Local exceptionName:String = "bmx_try_" + TCompilerAbiNamer.Sanitize(identity) + "_exception"
		Local result:String = indent + TGenericCIterators.GenericIteratorTryCatchEntryLabel(tryNode) + ": ;~n"
		result :+ indent + "{~n"
		result :+ indent + "    BBOBJECT " + exceptionName + ";~n"
		result :+ indent + "    bbExTry {~n"
		result :+ indent + "    case 0: {~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPushExState();~n"
		result :+ TGenericCIterators.EmitGenericIteratorResumeDispatch(body, stateExpression, indent + "        ")
		result :+ EmitSequentialBlock(body, ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "        ")
		result :+ indent + "        bbExLeave();~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    case 1: {~n"
		If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
		result :+ indent + "        " + exceptionName + " = bbExCatch();~n"
		For Local index:Int = 0 Until catches.length
			Local catchNode:TGenericTemplateNode = catches[index]
			If Not catchNode Or catchNode.children.length <> 2 Or catchNode.children[0].kind <> TEMPLATE_NODE_DECLARATION Then Continue
			Local declaration:TGenericTemplateNode = catchNode.children[0]
			If index Then result :+ " else " Else result :+ indent + "        "
			result :+ "if (" + TemplateCatchCondition(declaration.semanticType, exceptionName, ir, diagnostics) + ") {~n"
			Local catchLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			Local catchName:String = TGenericCDebug.GenericLocalName(declaration, ir)
			Local retainedCatch:Int = TGenericCIterators.GenericNodeContainsYield(catchNode.children[1])
			If retainedCatch Then catchName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(declaration)
			If retainedCatch Or ir.specialization.debugInstrumentation Then
				result :+ indent + "            " + catchName + " = (" + TGenericCTypes.CType(declaration.semanticType, ir) + ")" + exceptionName + ";~n"
			Else
				result :+ indent + "            " + TGenericCTypes.CValueDeclaration(declaration.semanticType, catchName, ir) + " = (" + TGenericCTypes.CType(declaration.semanticType, ir) + ")" + exceptionName + ";~n"
			End If
			result :+ indent + "            (void)" + catchName + ";~n"
			catchLocals.Insert(declaration.valueText.ToLower(), catchName)
			result :+ PrepareActivationClosureEnvironment(TGenericCClosures.ClosureActivationIdentity(catchNode), ownerMethod, catchLocals, declaration, catchName, indent + "            ")
			result :+ EmitSequentialBlock(catchNode.children[1], ir, ownerMethod, diagnostics, catchLocals, indent + "            ")
			result :+ indent + "        }"
		Next
		result :+ " else {~n"
		result :+ indent + "            bbExThrow((BBObject *)" + exceptionName + ");~n"
		result :+ indent + "        }~n"
		result :+ indent + "    } break;~n"
		result :+ indent + "    }~n"
		Return result + indent + "}~n"
	End Function

	Function TemplateCatchCondition:String(value:TTemplateTypeReference, exceptionName:String, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not value Then Return "0"
		If TGenericCTypes.EmbeddedTarget(ir) Then
			If value.kind = TEMPLATE_TYPE_BUILTIN Then
				Select value.symbolName.ToLower()
					Case "object" Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_OBJECT"
					Case "string" Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_STRING"
				End Select
			End If
			If value.kind = TEMPLATE_TYPE_ARRAY Then Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_ARRAY"
			Local picoReferenced:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
			If picoReferenced Then
				If picoReferenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_OBJECT && bmx_embedded_interface_cast(" + exceptionName + ".value, &" + picoReferenced.readableAbiName + "_ifc) != &bmx_embedded_null_object"
				If picoReferenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_CLASS Then Return exceptionName + ".kind == BMX_EMBEDDED_EXCEPTION_OBJECT && bmx_embedded_object_cast(" + exceptionName + ".value, &" + picoReferenced.readableAbiName + "_type) != &bmx_embedded_null_object"
			End If
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3072", TBccMessages.GenericEmbeddedGenericCatchTypePublishedCompactRuntimeDescriptor(value.CanonicalName()))]
			Return "0"
		End If
		If value.kind = TEMPLATE_TYPE_BUILTIN Then
			Select value.symbolName.ToLower()
				Case "object" Return "1"
				Case "string" Return "bbObjectStringcast((BBOBJECT)" + exceptionName + ") != (BBOBJECT)&bbEmptyString"
			End Select
		End If
		If value.kind = TEMPLATE_TYPE_ARRAY Then Return "bbObjectArraycast((BBOBJECT)" + exceptionName + ") != (BBOBJECT)&bbEmptyArray"
		Local referenced:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
		If referenced Then
			If referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then Return "bbInterfaceDowncast((BBObject *)" + exceptionName + ", (BBInterface *)&" + referenced.readableAbiName + "_ifc) != &bbNullObject"
			If referenced.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_CLASS Then Return "bbObjectDowncast((BBOBJECT)" + exceptionName + ", (BBClass *)&" + referenced.readableAbiName + ") != &bbNullObject"
		End If
		If value.kind = TEMPLATE_TYPE_NAMED And value.runtimeAbiName.length Then
			If value.runtimeKind = TEMPLATE_RUNTIME_INTERFACE Then Return "bbInterfaceDowncast((BBObject *)" + exceptionName + ", (BBInterface *)&" + value.runtimeAbiName + "_ifc) != &bbNullObject"
			If value.runtimeKind = TEMPLATE_RUNTIME_CLASS Then Return "bbObjectDowncast((BBOBJECT)" + exceptionName + ", (BBClass *)&" + value.runtimeAbiName + ") != &bbNullObject"
		End If
		diagnostics :+ [TCompilerDiagnostic.Create("BMXC3072", TBccMessages.GenericCatchTypeRuntimeMatcher(value.CanonicalName()))]
		Return "0"
	End Function

	Function EmitTemplateUsingCleanup:String(resources:TGenericTemplateNode[], ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String, clearResources:Int = False)
		Local result:String
		For Local index:Int = resources.length - 1 To 0 Step -1
			Local resource:TGenericTemplateNode = resources[index]
			If Not resource Or resource.kind <> TEMPLATE_NODE_BLOCK Or resource.valueText <> "using-resource" Or resource.children.length <> 2 Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3073", TBccMessages.GenericUsingCleanupContainsInvalidResourceRecord())]
				Continue
			End If
			Local declaration:TGenericTemplateNode = resource.children[0]
			Local reference:TGenericTemplateNode = New TGenericTemplateNode
			reference.kind = TEMPLATE_NODE_NAME
			reference.valueText = declaration.valueText
			reference.semanticType = declaration.semanticType
			reference.source = declaration.source
			result :+ indent + "if (" + TGenericCExpressions.EmitConditionExpression(reference, ir, ownerMethod, diagnostics, locals) + ") {~n"
			If TGenericCTypes.EmbeddedTarget(ir) Then
				Local frameName:String = "bmx_embedded_using_close_" + TCompilerAbiNamer.Sanitize(TGenericCTypes.SourceIdentity(resource)) + "_frame"
				result :+ indent + "    BMXEmbeddedExceptionFrame " + frameName + ";~n"
				result :+ indent + "    bmx_embedded_exception_enter(&" + frameName + ");~n"
				result :+ indent + "    switch (setjmp(" + frameName + ".buffer)) {~n"
			Else
				result :+ indent + "    bbExTry {~n"
			End If
			result :+ indent + "    case 0: {~n"
			If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPushExState();~n"
			result :+ indent + "        (void)" + TGenericCExpressions.EmitExpression(resource.children[1], ir, ownerMethod, diagnostics, locals) + ";~n"
			If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "        bmx_embedded_exception_leave();~n" Else result :+ indent + "        bbExLeave();~n"
			If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
			result :+ indent + "    } break;~n"
			result :+ indent + "    case 1: {"
			If ir.specialization.debugInstrumentation Then result :+ " bbOnDebugPopExState();"
			If TGenericCTypes.EmbeddedTarget(ir) Then result :+ " (void)bmx_embedded_exception_catch(); } break;~n" Else result :+ " (void)bbExCatch(); } break;~n"
			result :+ indent + "    }~n"
			result :+ indent + "}~n"
			If clearResources Then
				Local resourceName:String = String(locals.ValueForKey(declaration.valueText.ToLower()))
				If Not resourceName.length Then resourceName = TGenericCDebug.GenericLocalName(declaration, ir)
				result :+ indent + resourceName + " = " + TGenericCTypes.DefaultValue(declaration.semanticType, ir) + ";~n"
			End If
		Next
		Return result
	End Function

	Function EmitTemplateUsing:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		If Not node Or node.children.length < 2 Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3073", TBccMessages.GenericUsingRequiresResourceRecordsBody())]
			Return ""
		End If
		Local usingLocals:TMap = TGenericCExpressions.CloneLocals(locals)
		Local body:TGenericTemplateNode = node.children[node.children.length - 1]
		Local resources:TGenericTemplateNode[] = node.children[..node.children.length - 1]
		Local usingName:String = "bmx_" + TCompilerAbiNamer.Sanitize(node.identity)
		Local exceptionName:String = usingName + "_exception"
		Local failedName:String = usingName + "_failed"
		Local persistentUsing:Int = ownerMethod.isIteratorRoutine And TGenericCIterators.GenericNodeContainsYield(body)
		If TGenericCTypes.EmbeddedTarget(ir) And persistentUsing Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3073", TBccMessages.GenericEmbeddedGenericUsingNotYetRetainResourceAcrossYield())]
			Return ""
		End If
		Local result:String = indent + "{~n"
		For Local resource:TGenericTemplateNode = EachIn resources
			If Not resource Or resource.kind <> TEMPLATE_NODE_BLOCK Or resource.valueText <> "using-resource" Or resource.children.length <> 2 Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3073", TBccMessages.GenericUsingContainsInvalidResourceRecord())]
				Continue
			End If
			Local declaration:TGenericTemplateNode = resource.children[0]
			If Not TGenericCTypes.ManagedReferenceType(declaration.semanticType, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3073", TBccMessages.GenericUsingResourceRequiresClosedManagedIcloseableReference(declaration.valueText))]
				Continue
			End If
			Local resourceType:String = TGenericCTypes.CType(declaration.semanticType, ir)
			Local resourceName:String = TGenericCDebug.GenericLocalName(declaration, ir)
			If ownerMethod.isIteratorRoutine Then resourceName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(declaration)
			If Not TGenericCTypes.EmbeddedTarget(ir) And Not ownerMethod.isIteratorRoutine And Not ir.specialization.debugInstrumentation Then result :+ indent + "    " + resourceType + " volatile " + resourceName + " = " + TGenericCTypes.DefaultValue(declaration.semanticType, ir) + ";~n"
			result :+ indent + "    (void)" + resourceName + ";~n"
			usingLocals.Insert(declaration.valueText.ToLower(), resourceName)
		Next
		If Not persistentUsing Then
			If TGenericCTypes.EmbeddedTarget(ir) Then
				result :+ indent + "    BMXEmbeddedException " + exceptionName + " = {0};~n"
				result :+ indent + "    BMXEmbeddedRootSlot " + exceptionName + "_root_slot = { (void *)&" + exceptionName + ", BMX_EMBEDDED_ROOT_EXCEPTION, 0 };~n"
				result :+ indent + "    BMXEmbeddedRootFrame " + usingName + "_exception_root_frame;~n"
				result :+ indent + "    bmx_embedded_root_frame_enter(&" + usingName + "_exception_root_frame, &" + exceptionName + "_root_slot, 1);~n"
				result :+ indent + "    BMXEmbeddedExceptionFrame " + usingName + "_frame;~n"
				result :+ indent + "    int32_t " + failedName + " = 0;~n"
				result :+ indent + "    bmx_embedded_exception_enter(&" + usingName + "_frame);~n"
				result :+ indent + "    switch (setjmp(" + usingName + "_frame.buffer)) {~n"
			Else
				result :+ indent + "    BBOBJECT " + exceptionName + " = (BBOBJECT)&bbNullObject;~n"
				result :+ indent + "    BBINT " + failedName + " = 0;~n"
				result :+ indent + "    bbExTry {~n"
			End If
			result :+ indent + "    case 0: {~n"
			If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPushExState();~n"
		End If
		Local bodyIndent:String = indent + "        "
		If persistentUsing Then bodyIndent = indent + "    "
		For Local resource:TGenericTemplateNode = EachIn resources
			If Not resource Or resource.children.length <> 2 Then Continue
			Local declaration:TGenericTemplateNode = resource.children[0]
			If declaration.children.length = 1 Then
				result :+ bodyIndent + String(usingLocals.ValueForKey(declaration.valueText.ToLower())) + " = " + TGenericCExpressions.EmitExpression(declaration.children[0], ir, ownerMethod, diagnostics, usingLocals) + ";~n"
			End If
		Next
		result :+ EmitSequentialBlock(body, ir, ownerMethod, diagnostics, usingLocals, bodyIndent)
		If persistentUsing Then
			result :+ EmitTemplateUsingCleanup(resources, ir, ownerMethod, diagnostics, usingLocals, indent + "    ", True)
		Else
			If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "        bmx_embedded_exception_leave();~n" Else result :+ indent + "        bbExLeave();~n"
			If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
			result :+ indent + "    } break;~n"
			result :+ indent + "    case 1: {~n"
			If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
			If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "        " + exceptionName + " = bmx_embedded_exception_catch();~n" Else result :+ indent + "        " + exceptionName + " = bbExCatch();~n"
			result :+ indent + "        " + failedName + " = 1;~n"
			result :+ indent + "    } break;~n"
			result :+ indent + "    }~n"
			result :+ EmitTemplateUsingCleanup(resources, ir, ownerMethod, diagnostics, usingLocals, indent + "    ")
			If TGenericCTypes.EmbeddedTarget(ir) Then
				result :+ indent + "    if (" + failedName + ") { bmx_embedded_root_frame_leave(&" + usingName + "_exception_root_frame); bmx_embedded_exception_throw(" + exceptionName + "); }~n"
				result :+ indent + "    bmx_embedded_root_frame_leave(&" + usingName + "_exception_root_frame);~n"
			Else
				result :+ indent + "    if (" + failedName + ") bbExThrow((BBObject *)" + exceptionName + ");~n"
			End If
		End If
		Return result + indent + "}~n"
	End Function

	Function EmitBranch:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		If Not node Or node.children.length < 2 Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3050", TBccMessages.GenericIfNodeRequiresLeastConditionBody())]
			Return ""
		End If
		Local conditionedChildren:Int = node.children.length
		If conditionedChildren Mod 2 Then conditionedChildren :- 1
		Local result:String
		For Local index:Int = 0 Until conditionedChildren Step 2
			If Not TGenericCExpressions.TruthTypeSupported(node.children[index].semanticType, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3050", TBccMessages.GenericIfConditionRequiresClosedScalarTruthValue())]
				Return ""
			End If
			If index Then
				result :+ " else if "
			Else
				result :+ indent + "if "
			End If
			result :+ TGenericCExpressions.EmitConditionExpression(node.children[index], ir, ownerMethod, diagnostics, locals) + " {~n"
			result :+ EmitSequentialBlock(node.children[index + 1], ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "    ")
			result :+ indent + "}"
		Next
		If conditionedChildren <> node.children.length Then
			result :+ " else {~n"
			result :+ EmitSequentialBlock(node.children[node.children.length - 1], ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "    ")
			result :+ indent + "}"
		End If
		Return result + "~n"
	End Function

	Function EmitSelectComparison:String(selectorName:String, selectorType:TTemplateTypeReference, value:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap)
		Local valueExpression:String = TGenericCExpressions.EmitExpression(value, ir, ownerMethod, diagnostics, locals)
		If TGenericCTypes.StringTemplateType(selectorType) Then
			If TGenericCTypes.EmbeddedTarget(ir) Then Return "bmx_embedded_string_equals(" + selectorName + ", " + valueExpression + ") != 0"
			Return "bbStringEquals(" + selectorName + ", " + valueExpression + ") == 1"
		End If
		If TGenericSpecializationSupport.ScalarNumericType(selectorType) Or (selectorType And selectorType.kind = TEMPLATE_TYPE_NAMED And selectorType.runtimeKind = TEMPLATE_RUNTIME_ENUM) Then Return selectorName + " == " + valueExpression
		If TGenericCTypes.ManagedReferenceType(selectorType, ir) Then Return "(BBOBJECT)" + selectorName + " == (BBOBJECT)" + valueExpression
		diagnostics :+ [TCompilerDiagnostic.Create("BMXC3071", TBccMessages.GenericSelectSelectorSupportedClosedEqualityAbi(selectorType.CanonicalName()))]
		Return "0"
	End Function

	Function EmitSelect:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		If Not node Or Not node.children.length Or Not node.semanticType Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3071", TBccMessages.GenericSelectRequiresRetainedSelectorClosedSelectorType())]
			Return ""
		End If
		Local selectorType:String = TGenericCTypes.CType(node.semanticType, ir)
		If Not selectorType.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3071", TBccMessages.GenericSelectSelectorClosedCAbi())]
			Return ""
		End If
		Local selectorName:String = "bmx_" + TCompilerAbiNamer.Sanitize(node.identity) + "_value"
		Local result:String = indent + "{~n"
		result :+ indent + "    " + selectorType + " " + selectorName + " = " + TGenericCExpressions.EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ";~n"
		Local emittedCase:Int
		Local defaultNode:TGenericTemplateNode
		For Local index:Int = 1 Until node.children.length
			Local caseNode:TGenericTemplateNode = node.children[index]
			If caseNode.kind <> TEMPLATE_NODE_BLOCK Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3071", TBccMessages.GenericSelectContainsInvalidCaseRecord())]
				Continue
			End If
			If caseNode.valueText = "select-default" Then
				defaultNode = caseNode
				Continue
			End If
			If caseNode.valueText <> "select-case" Or caseNode.children.length < 2 Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3071", TBccMessages.GenericSelectCaseRequiresValuesBody())]
				Continue
			End If
			If emittedCase Then result :+ " else " Else result :+ indent + "    "
			result :+ "if ("
			For Local valueIndex:Int = 0 Until caseNode.children.length - 1
				If valueIndex Then result :+ " || "
				result :+ EmitSelectComparison(selectorName, node.semanticType, caseNode.children[valueIndex], ir, ownerMethod, diagnostics, locals)
			Next
			result :+ ") {~n"
			result :+ EmitSequentialBlock(caseNode.children[caseNode.children.length - 1], ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "        ")
			result :+ indent + "    }"
			emittedCase = True
		Next
		If defaultNode And defaultNode.children.length = 1 Then
			If emittedCase Then result :+ " else {~n" Else result :+ indent + "    {~n"
			result :+ EmitSequentialBlock(defaultNode.children[0], ir, ownerMethod, diagnostics, TGenericCExpressions.CloneLocals(locals), indent + "        ")
			result :+ indent + "    }"
		End If
		If emittedCase Or defaultNode Then result :+ "~n"
		Return result + indent + "}~n"
	End Function

	Function LoopTargetNode:Int(node:TGenericTemplateNode)
		Return node And (node.kind = TEMPLATE_NODE_DECLARATION Or node.kind = TEMPLATE_NODE_NAME Or node.kind = TEMPLATE_NODE_MEMBER Or node.kind = TEMPLATE_NODE_ARRAY_ELEMENT)
	End Function

	Function PrepareLoopClosureEnvironment:String(node:TGenericTemplateNode, ownerMethod:TCompilerGenericMethodIr, bodyLocals:TMap, headerNode:TGenericTemplateNode, headerExpression:String, indent:String)
		If Not node Or Not ownerMethod Then Return ""
		Return PrepareActivationClosureEnvironment(node.identity, ownerMethod, bodyLocals, headerNode, headerExpression, indent)
	End Function

	Function PrepareActivationClosureEnvironment:String(identity:String, ownerMethod:TCompilerGenericMethodIr, bodyLocals:TMap, headerNode:TGenericTemplateNode, headerExpression:String, indent:String)
		If Not identity.length Or Not ownerMethod Then Return ""
		Local environment:TCompilerGenericClosureEnvironmentIr = TCompilerGenericClosureEnvironmentIr(ownerMethod.activationClosureEnvironments.ValueForKey(identity))
		If Not environment Then Return ""
		Local result:String
		If ownerMethod.isIteratorRoutine Then
			result = indent + environment.localName + " = " + environment.abiName + "_new();~n"
			result :+ indent + ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorClosureEnvironmentFieldName(environment) + " = (BBOBJECT)" + environment.localName + ";~n"
		Else
			result = indent + "struct " + environment.abiName + "_obj *" + environment.localName + " = " + environment.abiName + "_new();~n"
		End If
		If environment.parent Then result :+ indent + environment.localName + "->" + environment.parentFieldName + " = (BBOBJECT)" + environment.parent.localName + ";~n"
		For Local capture:TCompilerGenericClosureCaptureIr = EachIn environment.captures
			Local fieldExpression:String = TGenericCClosures.ClosureEnvironmentField(environment, capture)
			bodyLocals.Insert(capture.name.ToLower(), fieldExpression)
			If headerNode And headerNode.kind = TEMPLATE_NODE_DECLARATION And capture.name.ToLower() = headerNode.valueText.ToLower() Then result :+ indent + fieldExpression + " = " + headerExpression + ";~n"
		Next
		Return result
	End Function

	Function EmitLoop:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap, indent:String)
		If Not node Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3051", TBccMessages.GenericLoopNodeMissing())]
			Return ""
		End If
		If Not node.identity.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3053", TBccMessages.GenericLoopCanonicalIdentity())]
			Return ""
		End If
		Local hasContinue:Int = HasLoopControl(node, node.identity, "continue")
		Local hasExit:Int = HasLoopControl(node, node.identity, "exit")
		If node.valueText = "while" Then
			If node.children.length <> 2 Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3051", TBccMessages.GenericNodeRequiresConditionBody())]
				Return ""
			End If
			If Not TGenericCExpressions.TruthTypeSupported(node.children[0].semanticType, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3051", TBccMessages.GenericConditionRequiresClosedScalarTruthValue())]
				Return ""
			End If
			Local bodyLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			Local result:String = indent + "while " + TGenericCExpressions.EmitConditionExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + " {~n"
			result :+ PrepareLoopClosureEnvironment(node, ownerMethod, bodyLocals, Null, "", indent + "    ")
			result :+ EmitSequentialBlock(node.children[1], ir, ownerMethod, diagnostics, bodyLocals, indent + "    ")
			If hasContinue Then result :+ indent + "    " + LoopControlLabel(node.identity, "continue") + ": ;~n"
			result :+ indent + "}~n"
			If hasExit Then result :+ indent + LoopControlLabel(node.identity, "exit") + ": ;~n"
			Return result
		End If
		If node.valueText = "repeat-forever" Then
			If node.children.length <> 1 Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3051", TBccMessages.GenericRepeatForeverNodeRequiresBody())]
				Return ""
			End If
			Local bodyLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			Local result:String = indent + "for (;;) {~n"
			result :+ PrepareLoopClosureEnvironment(node, ownerMethod, bodyLocals, Null, "", indent + "    ")
			result :+ EmitSequentialBlock(node.children[0], ir, ownerMethod, diagnostics, bodyLocals, indent + "    ")
			If hasContinue Then result :+ indent + "    " + LoopControlLabel(node.identity, "continue") + ": ;~n"
			result :+ indent + "}~n"
			If hasExit Then result :+ indent + LoopControlLabel(node.identity, "exit") + ": ;~n"
			Return result
		End If
		If node.valueText = "repeat-until" Then
			If node.children.length <> 2 Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3051", TBccMessages.GenericRepeatUntilNodeRequiresBodyCondition())]
				Return ""
			End If
			If Not TGenericCExpressions.TruthTypeSupported(node.children[1].semanticType, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3051", TBccMessages.GenericRepeatUntilConditionRequiresClosedScalarTruthValue())]
				Return ""
			End If
			Local bodyLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			Local result:String = indent + "do {~n"
			result :+ PrepareLoopClosureEnvironment(node, ownerMethod, bodyLocals, Null, "", indent + "    ")
			result :+ EmitSequentialBlock(node.children[0], ir, ownerMethod, diagnostics, bodyLocals, indent + "    ")
			If hasContinue Then result :+ indent + "    " + LoopControlLabel(node.identity, "continue") + ": ;~n"
			result :+ indent + "} while (!(" + TGenericCExpressions.EmitConditionExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + "));~n"
			If hasExit Then result :+ indent + LoopControlLabel(node.identity, "exit") + ": ;~n"
			Return result
		End If
		If node.valueText = "eachin-string" Then
			If node.children.length <> 3 Or Not LoopTargetNode(node.children[0]) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3054", TBccMessages.GenericStringEachinNodeRequiresLoopDeclarationTargetCollectionBody())]
				Return ""
			End If
			Local targetNode:TGenericTemplateNode = node.children[0]
			Local collectionNode:TGenericTemplateNode = node.children[1]
			If Not TGenericSpecializationSupport.ScalarNumericType(targetNode.semanticType) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3054", TBccMessages.GenericStringEachinRequiresClosedScalarNumericLoopVariable())]
				Return ""
			End If
			If Not collectionNode.semanticType Or collectionNode.semanticType.kind <> TEMPLATE_TYPE_BUILTIN Or collectionNode.semanticType.symbolName.ToLower() <> "string" Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3054", TBccMessages.GenericStringEachinRequiresClosedStringCollection())]
				Return ""
			End If
			Local localType:String = TGenericCTypes.CType(targetNode.semanticType, ir)
			Local targetName:String
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				targetName = TGenericCDebug.GenericLocalName(targetNode, ir)
				If ownerMethod.isIteratorRoutine Then targetName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(targetNode)
			Else
				targetName = TGenericCExpressions.EmitExpression(targetNode, ir, ownerMethod, diagnostics, locals)
			End If
			Local loopName:String = TCompilerAbiNamer.Sanitize(node.identity)
			Local collectionName:String = "bmx_" + loopName + "_collection"
			Local indexName:String = "bmx_" + loopName + "_index"
			Local elementName:String = "bmx_" + loopName + "_element"
			Local persistentEach:Int = ownerMethod.isIteratorRoutine And TGenericCIterators.GenericNodeContainsYield(node.children[2])
			If persistentEach Then
				Local statePrefix:String = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLoopFieldPrefix(node)
				collectionName = statePrefix + "_collection"
				indexName = statePrefix + "_index"
				elementName = statePrefix + "_element"
				If targetNode.kind = TEMPLATE_NODE_DECLARATION Then targetName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(targetNode)
			End If
			Local result:String = indent + "{~n"
			If persistentEach Then
				result :+ indent + "    " + collectionName + " = " + TGenericCExpressions.DebugManagedValue(TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals), collectionNode.semanticType, ir) + ";~n"
				result :+ indent + "    " + indexName + " = 0;~n"
			Else
				result :+ indent + "    BBSTRING " + collectionName + " = " + TGenericCExpressions.DebugManagedValue(TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals), collectionNode.semanticType, ir) + ";~n"
				result :+ indent + "    BBUINT " + indexName + " = 0;~n"
			End If
			result :+ indent + "    for (; " + indexName + " < (BBUINT)" + collectionName + "->length; " + indexName + " = " + indexName + " + 1) {~n"
			If persistentEach Then result :+ indent + "        " + elementName + " = (BBINT)" + collectionName + "->buf[" + indexName + "];~n" Else result :+ indent + "        BBINT " + elementName + " = (BBINT)" + collectionName + "->buf[" + indexName + "];~n"
			Local convertedElement:String = "((" + localType + ")(" + elementName + "))"
			Local bodyLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				If ownerMethod.isIteratorRoutine Or ir.specialization.debugInstrumentation Then result :+ indent + "        " + targetName + " = " + convertedElement + ";~n" Else result :+ indent + "        " + localType + " " + targetName + " = " + convertedElement + ";~n"
				bodyLocals.Insert(targetNode.valueText.ToLower(), targetName)
			Else
				result :+ indent + "        " + targetName + " = " + convertedElement + ";~n"
			End If
			result :+ PrepareLoopClosureEnvironment(node, ownerMethod, bodyLocals, targetNode, targetName, indent + "        ")
			result :+ EmitSequentialBlock(node.children[2], ir, ownerMethod, diagnostics, bodyLocals, indent + "        ")
			If hasContinue Then result :+ indent + "        " + LoopControlLabel(node.identity, "continue") + ": ;~n"
			result :+ indent + "    }~n"
			If hasExit Then result :+ indent + "    " + LoopControlLabel(node.identity, "exit") + ": ;~n"
			Return result + indent + "}~n"
		End If
		If node.valueText = "eachin-array" Then
			If node.children.length <> 3 Or Not LoopTargetNode(node.children[0]) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3055", TBccMessages.GenericManagedArrayEachinNodeRequiresLoopDeclarationTargetCollection())]
				Return ""
			End If
			Local targetNode:TGenericTemplateNode = node.children[0]
			Local collectionNode:TGenericTemplateNode = node.children[1]
			If Not TCompilerGenericSpecializationLowerer.SupportedManagedArrayType(collectionNode.semanticType, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3055", TBccMessages.GenericManagedArrayEachinRequiresClosedSupportedElementAbi())]
				Return ""
			End If
			If Not targetNode.semanticType Or Not TCompilerGenericSpecializationLowerer.SupportedType(targetNode.semanticType, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3055", TBccMessages.GenericManagedArrayEachinTargetClosedSupportedAbi())]
				Return ""
			End If
			Local elementType:String = TGenericCTypes.CType(collectionNode.semanticType.elementType, ir)
			Local targetType:String = TGenericCTypes.CType(targetNode.semanticType, ir)
			Local targetName:String
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				targetName = TGenericCDebug.GenericLocalName(targetNode, ir)
				If ownerMethod.isIteratorRoutine Then targetName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(targetNode)
			Else
				targetName = TGenericCExpressions.EmitExpression(targetNode, ir, ownerMethod, diagnostics, locals)
			End If
			Local loopName:String = TCompilerAbiNamer.Sanitize(node.identity)
			Local collectionName:String = "bmx_" + loopName + "_collection"
			Local indexName:String = "bmx_" + loopName + "_index"
			Local elementName:String = "bmx_" + loopName + "_element"
			Local persistentEach:Int = ownerMethod.isIteratorRoutine And TGenericCIterators.GenericNodeContainsYield(node.children[2])
			If persistentEach Then
				Local statePrefix:String = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLoopFieldPrefix(node)
				collectionName = statePrefix + "_collection"
				indexName = statePrefix + "_index"
				elementName = statePrefix + "_element"
				If targetNode.kind = TEMPLATE_NODE_DECLARATION Then targetName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(targetNode)
			End If
			Local result:String = indent + "{~n"
			If persistentEach Then
				result :+ indent + "    " + collectionName + " = " + TGenericCExpressions.DebugManagedValue(TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals), collectionNode.semanticType, ir) + ";~n"
				result :+ indent + "    " + indexName + " = 0;~n"
			Else
				If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "    BMXEmbeddedArray * " + collectionName + " = " + TGenericCExpressions.DebugManagedValue(TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals), collectionNode.semanticType, ir) + ";~n" Else result :+ indent + "    BBARRAY " + collectionName + " = " + TGenericCExpressions.DebugManagedValue(TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals), collectionNode.semanticType, ir) + ";~n"
				If TGenericCTypes.EmbeddedTarget(ir) Then result :+ indent + "    uint32_t " + indexName + " = 0;~n" Else result :+ indent + "    BBUINT " + indexName + " = 0;~n"
			End If
			If TGenericCTypes.EmbeddedTarget(ir) Then
				result :+ indent + "    for (; " + indexName + " < (uint32_t)" + collectionName + "->length; " + indexName + " = " + indexName + " + 1) {~n"
				If persistentEach Then result :+ indent + "        " + elementName + " = *((" + elementType + "*)bmx_embedded_array_element(" + collectionName + ", (int32_t)" + indexName + ", (uint32_t)sizeof(" + elementType + ")));~n" Else result :+ indent + "        " + elementType + " " + elementName + " = *((" + elementType + "*)bmx_embedded_array_element(" + collectionName + ", (int32_t)" + indexName + ", (uint32_t)sizeof(" + elementType + ")));~n"
			Else
				result :+ indent + "    for (; " + indexName + " < (BBUINT)" + collectionName + "->scales[0]; " + indexName + " = " + indexName + " + 1) {~n"
				If persistentEach Then result :+ indent + "        " + elementName + " = ((" + elementType + "*)BBARRAYDATA(" + collectionName + ", 1))[" + indexName + "];~n" Else result :+ indent + "        " + elementType + " " + elementName + " = ((" + elementType + "*)BBARRAYDATA(" + collectionName + ", 1))[" + indexName + "];~n"
			End If
			Local convertedElement:String = elementName
			Local objectElement:Int = TGenericCTypes.IsObjectType(collectionNode.semanticType.elementType)
			If objectElement And TGenericCTypes.StringTemplateType(targetNode.semanticType) Then
				result :+ indent + "        if (!bbObjectIsString((BBOBJECT)" + elementName + ")) continue;~n"
				convertedElement = "((BBSTRING)bbObjectStringcast((BBOBJECT)" + elementName + "))"
			Else If objectElement And targetNode.semanticType.kind = TEMPLATE_TYPE_ARRAY Then
				Local targetEncoding:String = TGenericCTypes.ArrayElementEncoding(targetNode.semanticType, ir)
				convertedElement = "bbArrayCastFromObject((BBOBJECT)" + elementName + ", ~q" + targetEncoding + "~q)"
			Else If collectionNode.semanticType.elementType.CanonicalName() <> targetNode.semanticType.CanonicalName() Then
				If targetNode.semanticType.kind = TEMPLATE_TYPE_BUILTIN And targetNode.semanticType.symbolName.ToLower() = "object" And (collectionNode.semanticType.elementType.kind = TEMPLATE_TYPE_ARRAY Or TGenericCTypes.ManagedReferenceType(collectionNode.semanticType.elementType, ir)) Then
					convertedElement = "((BBOBJECT)" + elementName + ")"
				Else
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3055", TBccMessages.GenericManagedArrayEachinAdaptElementTarget(collectionNode.semanticType.elementType.CanonicalName(), targetNode.semanticType.CanonicalName()))]
					Return ""
				End If
			End If
			Local bodyLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				If ownerMethod.isIteratorRoutine Or ir.specialization.debugInstrumentation Then result :+ indent + "        " + targetName + " = " + convertedElement + ";~n" Else result :+ indent + "        " + targetType + " " + targetName + " = " + convertedElement + ";~n"
				bodyLocals.Insert(targetNode.valueText.ToLower(), targetName)
			Else
				result :+ indent + "        " + targetName + " = " + convertedElement + ";~n"
			End If
			result :+ PrepareLoopClosureEnvironment(node, ownerMethod, bodyLocals, targetNode, targetName, indent + "        ")
			result :+ EmitSequentialBlock(node.children[2], ir, ownerMethod, diagnostics, bodyLocals, indent + "        ")
			If hasContinue Then result :+ indent + "        " + LoopControlLabel(node.identity, "continue") + ": ;~n"
			result :+ indent + "    }~n"
			If hasExit Then result :+ indent + "    " + LoopControlLabel(node.identity, "exit") + ": ;~n"
			Return result + indent + "}~n"
		End If
		If node.valueText = "eachin-static-array" Then
			If node.children.length <> 3 Or Not LoopTargetNode(node.children[0]) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3056", TBccMessages.GenericStaticarrayEachinNodeRequiresLoopDeclarationTargetCollectionBody())]
				Return ""
			End If
			Local targetNode:TGenericTemplateNode = node.children[0]
			Local collectionNode:TGenericTemplateNode = node.children[1]
			If Not TCompilerGenericSpecializationLowerer.SupportedStaticArrayType(collectionNode.semanticType, ir) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3056", TBccMessages.GenericStaticarrayEachinRequiresPositiveFixedExtentClosedSupportedElement())]
				Return ""
			End If
			Local numericStaticConversion:Int = TGenericSpecializationSupport.ScalarNumericType(collectionNode.semanticType.elementType) And TGenericSpecializationSupport.ScalarNumericType(targetNode.semanticType)
			Local exactStaticConversion:Int = targetNode.semanticType And targetNode.semanticType.CanonicalName() = collectionNode.semanticType.elementType.CanonicalName()
			If Not numericStaticConversion And Not exactStaticConversion Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3056", TBccMessages.GenericStaticarrayEachinRequiresExactElementTargetNumericConversion())]
				Return ""
			End If
			Local elementType:String = TGenericCTypes.CType(collectionNode.semanticType.elementType, ir)
			Local targetType:String = TGenericCTypes.CType(targetNode.semanticType, ir)
			Local targetName:String
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				targetName = TGenericCDebug.GenericLocalName(targetNode, ir)
				If ownerMethod.isIteratorRoutine Then targetName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(targetNode)
			Else
				targetName = TGenericCExpressions.EmitExpression(targetNode, ir, ownerMethod, diagnostics, locals)
			End If
			Local loopName:String = TCompilerAbiNamer.Sanitize(node.identity)
			Local collectionName:String = "bmx_" + loopName + "_collection"
			Local indexName:String = "bmx_" + loopName + "_index"
			Local elementName:String = "bmx_" + loopName + "_element"
			Local persistentEach:Int = ownerMethod.isIteratorRoutine And TGenericCIterators.GenericNodeContainsYield(node.children[2])
			If persistentEach Then
				Local prefix:String = TGenericCIterators.GenericIteratorLoopFieldPrefix(node)
				collectionName = ownerMethod.iteratorStateExpression + "->" + prefix + "_collection"
				indexName = ownerMethod.iteratorStateExpression + "->" + prefix + "_index"
				elementName = ownerMethod.iteratorStateExpression + "->" + prefix + "_element"
			End If
			Local result:String = indent + "{~n"
			If persistentEach Then
				result :+ indent + "    " + collectionName + " = " + TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals) + ";~n"
				result :+ indent + "    " + indexName + " = 0;~n"
			Else
				result :+ indent + "    " + elementType + " *" + collectionName + " = " + TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals) + ";~n"
				result :+ indent + "    BBUINT " + indexName + " = 0;~n"
			End If
			result :+ indent + "    for (; " + indexName + " < (BBUINT)" + collectionNode.semanticType.staticArrayLength + "; " + indexName + " = " + indexName + " + 1) {~n"
			If persistentEach Then result :+ indent + "        " + elementName + " = " + collectionName + "[" + indexName + "];~n" Else result :+ indent + "        " + elementType + " " + elementName + " = " + collectionName + "[" + indexName + "];~n"
			Local convertedElement:String = elementName
			If numericStaticConversion Then convertedElement = "((" + targetType + ")(" + elementName + "))"
			Local bodyLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				If ownerMethod.isIteratorRoutine Or ir.specialization.debugInstrumentation Then result :+ indent + "        " + targetName + " = " + convertedElement + ";~n" Else result :+ indent + "        " + targetType + " " + targetName + " = " + convertedElement + ";~n"
				bodyLocals.Insert(targetNode.valueText.ToLower(), targetName)
			Else
				result :+ indent + "        " + targetName + " = " + convertedElement + ";~n"
			End If
			result :+ PrepareLoopClosureEnvironment(node, ownerMethod, bodyLocals, targetNode, targetName, indent + "        ")
			result :+ EmitSequentialBlock(node.children[2], ir, ownerMethod, diagnostics, bodyLocals, indent + "        ")
			If hasContinue Then result :+ indent + "        " + LoopControlLabel(node.identity, "continue") + ": ;~n"
			result :+ indent + "    }~n"
			If hasExit Then result :+ indent + "    " + LoopControlLabel(node.identity, "exit") + ": ;~n"
			Return result + indent + "}~n"
		End If
		If node.valueText = "eachin-iterable" Or node.valueText = "eachin-iterator" Then
			If node.children.length <> 7 Or Not LoopTargetNode(node.children[0]) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericInterfaceEachinNodeRequiresLoopTargetCollectionIteratorType())]
				Return ""
			End If
			Local targetNode:TGenericTemplateNode = node.children[0]
			Local collectionNode:TGenericTemplateNode = node.children[1]
			Local iteratorTypeNode:TGenericTemplateNode = node.children[2]
			Local factoryNode:TGenericTemplateNode = node.children[3]
			Local advanceNode:TGenericTemplateNode = node.children[4]
			Local currentNode:TGenericTemplateNode = node.children[5]
			Local collectionInterface:TGenericSpecializationNode = TGenericCExpressions.InterfaceSpecialization(collectionNode.semanticType, ir)
			Local iteratorInterface:TGenericSpecializationNode = TGenericCExpressions.InterfaceSpecialization(iteratorTypeNode.semanticType, ir)
			If Not collectionInterface Then
				Local collectionType:TGenericSpecializationNode = TGenericCExpressions.TypeSpecialization(collectionNode.semanticType, ir)
				If collectionType Then
					If node.valueText = "eachin-iterable" Then collectionInterface = TGenericCExpressions.ImplementedInterfaceForOperation(collectionType, factoryNode, ir, diagnostics) Else collectionInterface = TGenericCExpressions.ImplementedInterfaceForOperation(collectionType, advanceNode, ir, diagnostics)
				End If
			End If
			If Not iteratorInterface Then
				Local iteratorType:TGenericSpecializationNode = TGenericCExpressions.TypeSpecialization(iteratorTypeNode.semanticType, ir)
				If iteratorType Then iteratorInterface = TGenericCExpressions.ImplementedInterfaceForOperation(iteratorType, advanceNode, ir, diagnostics)
			End If
			If Not collectionInterface Or Not iteratorInterface Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericIiterableIiteratorEachinRequiresCanonicalGenericInterfaceReceiverTypes())]
				Return ""
			End If
			If Not TGenericCExpressions.IteratorElementTypeSupported(currentNode.semanticType, ir) Or Not targetNode.semanticType Or targetNode.semanticType.CanonicalName() <> currentNode.semanticType.CanonicalName() Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericIiterableIiteratorEachinRequiresExactlyMatchingClosedSupportedValue())]
				Return ""
			End If
			Local advanceMethod:TCompilerGenericMethodIr = TGenericCExpressions.InterfaceOperation(iteratorInterface, advanceNode, ir, diagnostics)
			Local currentMethod:TCompilerGenericMethodIr = TGenericCExpressions.InterfaceOperation(iteratorInterface, currentNode, ir, diagnostics)
			Local factoryMethod:TCompilerGenericMethodIr
			If node.valueText = "eachin-iterable" Then factoryMethod = TGenericCExpressions.InterfaceOperation(collectionInterface, factoryNode, ir, diagnostics)
			If Not advanceMethod Or Not currentMethod Or (node.valueText = "eachin-iterable" And Not factoryMethod) Then Return ""
			Local targetType:String = TGenericCTypes.CType(targetNode.semanticType, ir)
			Local targetName:String
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				targetName = TGenericCDebug.GenericLocalName(targetNode, ir)
				If ownerMethod.isIteratorRoutine Then targetName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(targetNode)
			Else
				targetName = TGenericCExpressions.EmitExpression(targetNode, ir, ownerMethod, diagnostics, locals)
			End If
			Local loopName:String = TCompilerAbiNamer.Sanitize(node.identity)
			Local collectionName:String = "bmx_" + loopName + "_collection"
			Local iteratorName:String = "bmx_" + loopName + "_iterator"
			Local elementName:String = "bmx_" + loopName + "_element"
			Local closeableName:String = "bmx_" + loopName + "_closeable"
			Local persistentEach:Int = ownerMethod.isIteratorRoutine And TGenericCIterators.GenericNodeContainsYield(node.children[6])
			If persistentEach Then
				Local statePrefix:String = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLoopFieldPrefix(node)
				collectionName = statePrefix + "_collection"
				iteratorName = statePrefix + "_iterator"
				closeableName = statePrefix + "_closeable"
				If targetNode.kind = TEMPLATE_NODE_DECLARATION Then targetName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(targetNode)
			End If
			Local exceptionName:String = "bmx_" + loopName + "_exception"
			Local failedName:String = "bmx_" + loopName + "_failed"
			Local loopIndent:String = indent + "        "
			If persistentEach Then loopIndent = indent + "    "
			Local result:String = indent + "{~n"
			If TGenericCTypes.EmbeddedTarget(ir) Then
				If persistentEach Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericEmbeddedGenericInterfaceEachinNotYetRetainIteratorAcross())]
					Return ""
				End If
				result :+ indent + "    BMXEmbeddedObject *" + collectionName + " = (BMXEmbeddedObject *)(" + TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals) + ");~n"
				If node.valueText = "eachin-iterable" Then
					result :+ indent + "    BMXEmbeddedObject *" + iteratorName + " = (BMXEmbeddedObject *)" + TGenericCExpressions.EmitInterfaceOperation(collectionInterface, factoryNode, factoryMethod, collectionName, ir, ownerMethod, diagnostics, locals) + ";~n"
				Else
					result :+ indent + "    BMXEmbeddedObject *" + iteratorName + " = " + collectionName + ";~n"
				End If
				result :+ indent + "    const BMXEmbeddedInterfaceDescriptor " + closeableName + "_descriptor = { ~qICloseable~q, ~qbrl_blitz_ICloseable~q };~n"
				result :+ indent + "    BMXEmbeddedObject *" + closeableName + " = (BMXEmbeddedObject *)bmx_embedded_interface_cast((void *)" + iteratorName + ", &" + closeableName + "_descriptor);~n"
				result :+ indent + "    while (" + TGenericCExpressions.EmitInterfaceOperation(iteratorInterface, advanceNode, advanceMethod, iteratorName, ir, ownerMethod, diagnostics, locals) + ") {~n"
				result :+ indent + "        " + targetType + " " + elementName + " = " + TGenericCExpressions.EmitInterfaceOperation(iteratorInterface, currentNode, currentMethod, iteratorName, ir, ownerMethod, diagnostics, locals) + ";~n"
				Local picoBodyLocals:TMap = TGenericCExpressions.CloneLocals(locals)
				If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
					result :+ indent + "        " + targetType + " " + targetName + " = " + elementName + ";~n"
					picoBodyLocals.Insert(targetNode.valueText.ToLower(), targetName)
				Else
					result :+ indent + "        " + targetName + " = " + elementName + ";~n"
				End If
				result :+ EmitSequentialBlock(node.children[6], ir, ownerMethod, diagnostics, picoBodyLocals, indent + "        ")
				If hasContinue Then result :+ indent + "        " + LoopControlLabel(node.identity, "continue") + ": ;~n"
				result :+ indent + "    }~n"
				result :+ EmitGenericIteratorCleanup(closeableName, ir, indent + "    ")
				If hasExit Then result :+ indent + "    " + LoopControlLabel(node.identity, "exit") + ": ;~n"
				Return result + indent + "}~n"
			End If
			' Canonical Type expressions have their closed struct-pointer ABI, while
			' Interface dispatch intentionally stores the evaluate-once receiver as
			' the runtime object base. C does not implicitly convert between those
			' two struct-pointer types, so make the managed upcast explicit.
			If persistentEach Then result :+ indent + "    " + collectionName + " = (BBOBJECT)(" + TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals) + ");~n" Else result :+ indent + "    BBOBJECT " + collectionName + " = (BBOBJECT)(" + TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals) + ");~n"
			If node.valueText = "eachin-iterable" Then
				If persistentEach Then result :+ indent + "    " + iteratorName + " = " + TGenericCExpressions.EmitInterfaceOperation(collectionInterface, factoryNode, factoryMethod, collectionName, ir, ownerMethod, diagnostics, locals) + ";~n" Else result :+ indent + "    BBOBJECT " + iteratorName + " = " + TGenericCExpressions.EmitInterfaceOperation(collectionInterface, factoryNode, factoryMethod, collectionName, ir, ownerMethod, diagnostics, locals) + ";~n"
			Else
				If persistentEach Then result :+ indent + "    " + iteratorName + " = " + collectionName + ";~n" Else result :+ indent + "    BBOBJECT " + iteratorName + " = " + collectionName + ";~n"
			End If
			If persistentEach Then
				result :+ indent + "    " + closeableName + " = (BBOBJECT)bbInterfaceDowncast((BBObject *)" + iteratorName + ", (BBInterface *)&brl_blitz_ICloseable_ifc);~n"
			Else
				result :+ indent + "    BBOBJECT " + closeableName + " = (BBOBJECT)bbInterfaceDowncast((BBObject *)" + iteratorName + ", (BBInterface *)&brl_blitz_ICloseable_ifc);~n"
				result :+ indent + "    BBOBJECT " + exceptionName + " = (BBOBJECT)&bbNullObject;~n"
				result :+ indent + "    BBINT " + failedName + " = 0;~n"
				result :+ indent + "    bbExTry {~n"
				result :+ indent + "    case 0: {~n"
				If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPushExState();~n"
			End If
			result :+ loopIndent + "while (" + TGenericCExpressions.EmitInterfaceOperation(iteratorInterface, advanceNode, advanceMethod, iteratorName, ir, ownerMethod, diagnostics, locals) + ") {~n"
			result :+ loopIndent + "    " + targetType + " " + elementName + " = " + TGenericCExpressions.EmitInterfaceOperation(iteratorInterface, currentNode, currentMethod, iteratorName, ir, ownerMethod, diagnostics, locals) + ";~n"
			Local bodyLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				If ownerMethod.isIteratorRoutine Or ir.specialization.debugInstrumentation Then result :+ loopIndent + "    " + targetName + " = " + elementName + ";~n" Else result :+ loopIndent + "    " + targetType + " " + targetName + " = " + elementName + ";~n"
				bodyLocals.Insert(targetNode.valueText.ToLower(), targetName)
			Else
				result :+ loopIndent + "    " + targetName + " = " + elementName + ";~n"
			End If
			result :+ PrepareLoopClosureEnvironment(node, ownerMethod, bodyLocals, targetNode, targetName, loopIndent + "    ")
			result :+ EmitSequentialBlock(node.children[6], ir, ownerMethod, diagnostics, bodyLocals, loopIndent + "    ")
			If hasContinue Then result :+ loopIndent + "    " + LoopControlLabel(node.identity, "continue") + ": ;~n"
			result :+ loopIndent + "}~n"
			If persistentEach Then
				result :+ EmitGenericIteratorCleanup(closeableName, ir, indent + "    ", True)
			Else
				result :+ indent + "        bbExLeave();~n"
				If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
				result :+ indent + "    } break;~n"
				result :+ indent + "    case 1: {~n"
				If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
				result :+ indent + "        " + exceptionName + " = bbExCatch();~n"
				result :+ indent + "        " + failedName + " = 1;~n"
				result :+ indent + "    } break;~n"
				result :+ indent + "    }~n"
				result :+ EmitGenericIteratorCleanup(closeableName, ir, indent + "    ")
				result :+ indent + "    if (" + failedName + ") bbExThrow((BBObject *)" + exceptionName + ");~n"
			End If
			If hasExit Then result :+ indent + "    " + LoopControlLabel(node.identity, "exit") + ": ;~n"
			Return result + indent + "}~n"
		End If
		If node.valueText = "eachin-object-enumerator" Then
			If node.children.length <> 8 Or Not LoopTargetNode(node.children[0]) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericObjectenumeratorEachinNodeRequiresLoopTargetCollectionIteratorType())]
				Return ""
			End If
			Local targetNode:TGenericTemplateNode = node.children[0]
			Local collectionNode:TGenericTemplateNode = node.children[1]
			Local iteratorTypeNode:TGenericTemplateNode = node.children[2]
			Local factoryNode:TGenericTemplateNode = node.children[3]
			Local advanceNode:TGenericTemplateNode = node.children[4]
			Local currentNode:TGenericTemplateNode = node.children[5]
			Local adaptationNode:TGenericTemplateNode = node.children[6]
			Local collectionType:TGenericSpecializationNode = TGenericCExpressions.TypeSpecialization(collectionNode.semanticType, ir)
			Local iteratorType:TGenericSpecializationNode = TGenericCExpressions.TypeSpecialization(iteratorTypeNode.semanticType, ir)
			Local ordinaryCollection:Int = collectionNode.semanticType And collectionNode.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS And collectionNode.semanticType.runtimeAbiName.length > 0
			Local ordinaryIterator:Int = iteratorTypeNode.semanticType And iteratorTypeNode.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS And iteratorTypeNode.semanticType.runtimeAbiName.length > 0
			If (Not collectionType And Not ordinaryCollection) Or (Not iteratorType And Not ordinaryIterator) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericObjectenumeratorEachinRequiresCanonicalGenericPublishedOrdinaryTypeCollection())]
				Return ""
			End If
			If Not TGenericCTypes.IsObjectType(currentNode.semanticType) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericObjectenumeratorNextobjectOperationRetainObjectResult())]
				Return ""
			End If
			If Not adaptationNode.semanticType Or Not targetNode.semanticType Or adaptationNode.semanticType.CanonicalName() <> targetNode.semanticType.CanonicalName() Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericObjectenumeratorAdaptationNotMatchClosedLoopTargetType())]
				Return ""
			End If
			Local targetClass:TGenericSpecializationNode
			Local targetInterface:TGenericSpecializationNode
			Local ordinaryTargetKind:Int
			Local ordinaryTargetAbiName:String
			Select adaptationNode.valueText
				Case "object-direct"
					If Not TGenericCTypes.IsObjectType(targetNode.semanticType) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericObjectenumeratorDirectAdaptationRequiresObjectLoopTarget())]
						Return ""
					End If
				Case "object-string"
					If Not TGenericCTypes.StringTemplateType(targetNode.semanticType) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericObjectenumeratorStringAdaptationRequiresStringLoopTarget())]
						Return ""
					End If
				Case "object-checked-cast"
					targetClass = TGenericCExpressions.TypeSpecialization(adaptationNode.semanticType, ir)
					targetInterface = TGenericCExpressions.InterfaceSpecialization(adaptationNode.semanticType, ir)
					If Not targetClass And Not targetInterface Then
						ordinaryTargetKind = adaptationNode.semanticType.runtimeKind
						ordinaryTargetAbiName = adaptationNode.semanticType.runtimeAbiName
						If ordinaryTargetKind = TEMPLATE_RUNTIME_NONE Or Not ordinaryTargetAbiName.length Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericObjectenumeratorTargetCanonicalGenericPublishedOrdinaryTypeInterfaceRuntime(adaptationNode.semanticType.CanonicalName()))]
							Return ""
						End If
					End If
				Default
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericObjectenumeratorUnknownAdaptationRecord(adaptationNode.valueText))]
					Return ""
			End Select
			Local factoryMethod:TCompilerGenericMethodIr
			Local advanceMethod:TCompilerGenericMethodIr
			Local currentMethod:TCompilerGenericMethodIr
			If collectionType Then factoryMethod = TGenericCDeclarations.TypeOperation(collectionType, factoryNode, ir, diagnostics)
			If iteratorType Then
				advanceMethod = TGenericCDeclarations.TypeOperation(iteratorType, advanceNode, ir, diagnostics)
				currentMethod = TGenericCDeclarations.TypeOperation(iteratorType, currentNode, ir, diagnostics)
			End If
			If (collectionType And Not factoryMethod) Or (iteratorType And (Not advanceMethod Or Not currentMethod)) Then Return ""
			If ordinaryCollection And factoryNode.runtimeDispatchKind <> TEMPLATE_DISPATCH_ORDINARY_CLASS Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryObjectenumeratorFactoryOperationPublishedVirtualSlotOrdinal())]
				Return ""
			End If
			If ordinaryIterator And (advanceNode.runtimeDispatchKind <> TEMPLATE_DISPATCH_ORDINARY_CLASS Or currentNode.runtimeDispatchKind <> TEMPLATE_DISPATCH_ORDINARY_CLASS) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryObjectenumeratorIteratorOperationsPublishedVirtualSlotOrdinals())]
				Return ""
			End If
			Local targetName:String
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				targetName = TGenericCDebug.GenericLocalName(targetNode, ir)
				If ownerMethod.isIteratorRoutine Then targetName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(targetNode)
			Else
				targetName = TGenericCExpressions.EmitExpression(targetNode, ir, ownerMethod, diagnostics, locals)
			End If
			Local loopName:String = TCompilerAbiNamer.Sanitize(node.identity)
			Local collectionName:String = "bmx_" + loopName + "_collection"
			Local iteratorName:String = "bmx_" + loopName + "_iterator"
			Local elementName:String = "bmx_" + loopName + "_element"
			Local closeableName:String = "bmx_" + loopName + "_closeable"
			Local persistentEach:Int = ownerMethod.isIteratorRoutine And TGenericCIterators.GenericNodeContainsYield(node.children[7])
			If persistentEach Then
				Local statePrefix:String = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLoopFieldPrefix(node)
				collectionName = statePrefix + "_collection"
				iteratorName = statePrefix + "_iterator"
				closeableName = statePrefix + "_closeable"
				If targetNode.kind = TEMPLATE_NODE_DECLARATION Then targetName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(targetNode)
			End If
			Local exceptionName:String = "bmx_" + loopName + "_exception"
			Local failedName:String = "bmx_" + loopName + "_failed"
			Local loopIndent:String = indent + "        "
			If persistentEach Then loopIndent = indent + "    "
			Local collectionCType:String = TGenericCTypes.CType(collectionNode.semanticType, ir)
			Local iteratorCType:String = TGenericCTypes.CType(iteratorTypeNode.semanticType, ir)
			If Not collectionCType.length Or Not iteratorCType.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryObjectenumeratorReceiverClosedCAbiReferenceType())]
				Return ""
			End If
			Local factoryExpression:String
			If collectionType Then factoryExpression = TGenericCExpressions.EmitTypeOperation(collectionType, factoryNode, factoryMethod, collectionName, ir, ownerMethod, diagnostics, locals) Else factoryExpression = TGenericCExpressions.EmitOrdinaryClassOperation(factoryNode, collectionName, ir, diagnostics, ownerMethod, locals)
			Local advanceExpression:String
			Local currentExpression:String
			If iteratorType Then
				advanceExpression = TGenericCExpressions.EmitTypeOperation(iteratorType, advanceNode, advanceMethod, iteratorName, ir, ownerMethod, diagnostics, locals)
				currentExpression = TGenericCExpressions.EmitTypeOperation(iteratorType, currentNode, currentMethod, iteratorName, ir, ownerMethod, diagnostics, locals)
			Else
				advanceExpression = TGenericCExpressions.EmitOrdinaryClassOperation(advanceNode, iteratorName, ir, diagnostics, ownerMethod, locals)
				currentExpression = TGenericCExpressions.EmitOrdinaryClassOperation(currentNode, iteratorName, ir, diagnostics, ownerMethod, locals)
			End If
			If Not factoryExpression.length Or Not advanceExpression.length Or Not currentExpression.length Then Return ""
			Local result:String = indent + "{~n"
			If persistentEach Then
				result :+ indent + "    " + collectionName + " = " + TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals) + ";~n"
				result :+ indent + "    " + iteratorName + " = " + factoryExpression + ";~n"
				result :+ indent + "    " + closeableName + " = (BBOBJECT)bbInterfaceDowncast((BBObject *)" + iteratorName + ", (BBInterface *)&brl_blitz_ICloseable_ifc);~n"
			Else
				result :+ indent + "    " + collectionCType + " " + collectionName + " = " + TGenericCExpressions.EmitExpression(collectionNode, ir, ownerMethod, diagnostics, locals) + ";~n"
				result :+ indent + "    " + iteratorCType + " " + iteratorName + " = " + factoryExpression + ";~n"
				result :+ indent + "    BBOBJECT " + closeableName + " = (BBOBJECT)bbInterfaceDowncast((BBObject *)" + iteratorName + ", (BBInterface *)&brl_blitz_ICloseable_ifc);~n"
				result :+ indent + "    BBOBJECT " + exceptionName + " = (BBOBJECT)&bbNullObject;~n"
				result :+ indent + "    BBINT " + failedName + " = 0;~n"
				result :+ indent + "    bbExTry {~n"
				result :+ indent + "    case 0: {~n"
				If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPushExState();~n"
			End If
			result :+ loopIndent + "while (" + advanceExpression + ") {~n"
			result :+ loopIndent + "    BBOBJECT " + elementName + "_object = " + currentExpression + ";~n"
			Local targetType:String = TGenericCTypes.CType(targetNode.semanticType, ir)
			Local convertedElement:String = elementName + "_object"
			Local filterNull:Int = True
			If adaptationNode.valueText = "object-string" Then
				result :+ loopIndent + "    if (!bbObjectIsString((BBOBJECT)" + elementName + "_object)) { continue; }~n"
				convertedElement = "((BBSTRING)bbObjectStringcast((BBOBJECT)" + elementName + "_object))"
				filterNull = False
			Else If targetClass Then
				convertedElement = "((struct " + targetClass.readableAbiName + "_obj *)bbObjectDowncast((BBOBJECT)" + elementName + "_object, (BBClass *)&" + targetClass.readableAbiName + "))"
			Else If targetInterface Then
				convertedElement = "((BBOBJECT)bbInterfaceDowncast((BBOBJECT)" + elementName + "_object, (BBINTERFACE)&" + targetInterface.readableAbiName + "_ifc))"
			Else If ordinaryTargetKind = TEMPLATE_RUNTIME_CLASS Then
				convertedElement = "((struct " + ordinaryTargetAbiName + "_obj *)bbObjectDowncast((BBOBJECT)" + elementName + "_object, (BBClass *)&" + ordinaryTargetAbiName + "))"
			Else If ordinaryTargetKind = TEMPLATE_RUNTIME_INTERFACE Then
				convertedElement = "((BBOBJECT)bbInterfaceDowncast((BBOBJECT)" + elementName + "_object, (BBINTERFACE)&" + ordinaryTargetAbiName + "_ifc))"
			Else If adaptationNode.valueText = "object-checked-cast"
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericObjectenumeratorTargetUnknownOrdinaryRuntimeCastKind(adaptationNode.semanticType.CanonicalName(), ordinaryTargetKind))]
				Return ""
			End If
			result :+ loopIndent + "    " + targetType + " " + elementName + " = " + convertedElement + ";~n"
			If filterNull Then result :+ loopIndent + "    if ((BBOBJECT)" + elementName + " == (BBOBJECT)&bbNullObject) { continue; }~n"
			Local bodyLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				If ownerMethod.isIteratorRoutine Or ir.specialization.debugInstrumentation Then result :+ loopIndent + "    " + targetName + " = " + elementName + ";~n" Else result :+ loopIndent + "    " + targetType + " " + targetName + " = " + elementName + ";~n"
				result :+ loopIndent + "    (void)" + targetName + ";~n"
				bodyLocals.Insert(targetNode.valueText.ToLower(), targetName)
			Else
				result :+ loopIndent + "    " + targetName + " = " + elementName + ";~n"
			End If
			result :+ PrepareLoopClosureEnvironment(node, ownerMethod, bodyLocals, targetNode, targetName, loopIndent + "    ")
			result :+ EmitSequentialBlock(node.children[7], ir, ownerMethod, diagnostics, bodyLocals, loopIndent + "    ")
			If hasContinue Then result :+ loopIndent + "    " + LoopControlLabel(node.identity, "continue") + ": ;~n"
			result :+ loopIndent + "}~n"
			If persistentEach Then
				result :+ EmitGenericIteratorCleanup(closeableName, ir, indent + "    ", True)
			Else
				result :+ indent + "        bbExLeave();~n"
				If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
				result :+ indent + "    } break;~n"
				result :+ indent + "    case 1: {~n"
				If ir.specialization.debugInstrumentation Then result :+ indent + "        bbOnDebugPopExState();~n"
				result :+ indent + "        " + exceptionName + " = bbExCatch();~n"
				result :+ indent + "        " + failedName + " = 1;~n"
				result :+ indent + "    } break;~n"
				result :+ indent + "    }~n"
				result :+ EmitGenericIteratorCleanup(closeableName, ir, indent + "    ")
				result :+ indent + "    if (" + failedName + ") bbExThrow((BBObject *)" + exceptionName + ");~n"
			End If
			If hasExit Then result :+ indent + "    " + LoopControlLabel(node.identity, "exit") + ": ;~n"
			Return result + indent + "}~n"
		End If
		If node.valueText.StartsWith("for-") Then
			If node.valueText <> "for-to" And node.valueText <> "for-to-down" And node.valueText <> "for-until" And node.valueText <> "for-until-down" Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3052", TBccMessages.GenericRangeUnknownRangeIdentity(node.valueText))]
				Return ""
			End If
			If node.children.length <> 5 Or Not LoopTargetNode(node.children[0]) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3052", TBccMessages.GenericRangeNodeRequiresLoopDeclarationTargetInitializerLimitStep())]
				Return ""
			End If
			Local targetNode:TGenericTemplateNode = node.children[0]
			If Not TGenericSpecializationSupport.ScalarNumericType(targetNode.semanticType) Or Not TGenericSpecializationSupport.ScalarNumericType(node.children[1].semanticType) Or Not TGenericSpecializationSupport.ScalarNumericType(node.children[2].semanticType) Or Not TGenericSpecializationSupport.ScalarNumericType(node.children[3].semanticType) Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3052", TBccMessages.GenericRangeRequiresClosedScalarNumericVariableInitializerLimitStep())]
				Return ""
			End If
			Local localType:String = TGenericCTypes.CType(targetNode.semanticType, ir)
			Local targetName:String
			Local initialization:String
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then
				If ownerMethod.isIteratorRoutine Then targetName = ownerMethod.iteratorStateExpression + "->" + TGenericCIterators.GenericIteratorLocalFieldName(targetNode) Else targetName = TGenericCDebug.GenericLocalName(targetNode, ir)
			Else
				targetName = TGenericCExpressions.EmitExpression(targetNode, ir, ownerMethod, diagnostics, locals)
			End If
			Local comparison:String = "<"
			If node.valueText.Contains("-to") Then comparison = "<="
			If node.valueText.EndsWith("-down") Then
				comparison = ">"
				If node.valueText.Contains("-to") Then comparison = ">="
			End If
			Local initialValue:String = "((" + localType + ")(" + TGenericCExpressions.EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + "))"
			Local limitValue:String = "((" + localType + ")(" + TGenericCExpressions.EmitExpression(node.children[2], ir, ownerMethod, diagnostics, locals) + "))"
			Local stepValue:String = "((" + localType + ")(" + TGenericCExpressions.EmitExpression(node.children[3], ir, ownerMethod, diagnostics, locals) + "))"
			If targetNode.kind = TEMPLATE_NODE_DECLARATION And Not ir.specialization.debugInstrumentation And Not ownerMethod.isIteratorRoutine Then initialization = localType + " " + targetName + " = " + initialValue Else initialization = targetName + " = " + initialValue
			Local result:String = indent + "for (" + initialization + "; " + targetName + " " + comparison + " " + limitValue + "; " + targetName + " = " + targetName + " + " + stepValue + ") {~n"
			Local bodyLocals:TMap = TGenericCExpressions.CloneLocals(locals)
			If targetNode.kind = TEMPLATE_NODE_DECLARATION Then bodyLocals.Insert(targetNode.valueText.ToLower(), targetName)
			result :+ PrepareLoopClosureEnvironment(node, ownerMethod, bodyLocals, targetNode, targetName, indent + "    ")
			result :+ EmitSequentialBlock(node.children[4], ir, ownerMethod, diagnostics, bodyLocals, indent + "    ")
			If hasContinue Then result :+ indent + "    " + LoopControlLabel(node.identity, "continue") + ": ;~n"
			Local rangeEnvironment:TCompilerGenericClosureEnvironmentIr = TCompilerGenericClosureEnvironmentIr(ownerMethod.activationClosureEnvironments.ValueForKey(node.identity))
			If targetNode.kind = TEMPLATE_NODE_DECLARATION And rangeEnvironment And rangeEnvironment.capturesByName.Contains(targetNode.valueText.ToLower()) Then result :+ indent + "    " + targetName + " = " + String(bodyLocals.ValueForKey(targetNode.valueText.ToLower())) + ";~n"
			result :+ indent + "}~n"
			If hasExit Then result :+ indent + LoopControlLabel(node.identity, "exit") + ": ;~n"
			Return result
		End If
		diagnostics :+ [TCompilerDiagnostic.Create("BMXC3051", TBccMessages.GenericLoopKindUnsupported(node.valueText))]
		Return ""
	End Function

	Function HasLoopControl:Int(node:TGenericTemplateNode, identity:String, controlKind:String)
		If Not node Then Return False
		If node.kind = TEMPLATE_NODE_LOOP_CONTROL And node.identity = identity And node.valueText = controlKind Then Return True
		For Local child:TGenericTemplateNode = EachIn node.children
			If HasLoopControl(child, identity, controlKind) Then Return True
		Next
		Return False
	End Function

	Function LoopControlLabel:String(identity:String, controlKind:String)
		Return "bmx_" + TCompilerAbiNamer.Sanitize(identity) + "_" + controlKind
	End Function
End Type
