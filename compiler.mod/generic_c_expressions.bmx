' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_specialization_lowering.bmx"
Import "generic_c_types.bmx"
Import "generic_c_closures.bmx"
Import "generic_c_declarations.bmx"
Import "generic_c_debug.bmx"

Type TGenericCExpressions
	Function GenericBuiltinType:Int(value:TTemplateTypeReference, name:String)
		Return value And value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = name
	End Function

	Function IsGenericObjectHook:Int(candidate:TCompilerGenericMethodIr)
		If candidate.isDestructor Or candidate.isStatic Or candidate.isTypeFunction Then Return False
		For Local parameter:TGenericTemplateValueParameter = EachIn candidate.parameters
			If parameter.passingMode <> PARAMETER_PASS_VALUE Or Not GenericBuiltinType(parameter.semanticType, "object") Then Return False
		Next
		Select candidate.name.ToLower()
			Case "tostring"
				Return candidate.parameters.length = 0 And GenericBuiltinType(candidate.returnType, "string")
			Case "compare", "equals"
				Return candidate.parameters.length = 1 And GenericBuiltinType(candidate.returnType, "int")
			Case "sendmessage"
				Return candidate.parameters.length = 2 And GenericBuiltinType(candidate.returnType, "object")
			Case "hashcode"
				Return candidate.parameters.length = 0 And GenericBuiltinType(candidate.returnType, "uint")
		End Select
		Return False
	End Function

	Function EmbeddedGenericArrayInitializer:String(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not TGenericCTypes.EmbeddedGenericStructValueType(value, ir) Then Return "0"
		Return "bbStructElementInit_" + TGenericCTypes.StructAbiName(value, ir)
	End Function

	Function InterfaceSpecialization:TGenericSpecializationNode(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		Local result:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
		If result And result.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then Return result
		Return Null
	End Function

	Function InterfaceOperation:TCompilerGenericMethodIr(interfaceNode:TGenericSpecializationNode, operation:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not interfaceNode Or Not operation Or Not operation.referencedSymbol Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericInterfaceOperationCanonicalSymbolicIdentity())]
			Return Null
		End If
		Local methods:TCompilerGenericMethodIr[] = TCompilerGenericSpecializationLowerer.EffectiveInterfaceMethods(interfaceNode, ir, diagnostics)
		Local result:TCompilerGenericMethodIr
		For Local candidateMethod:TCompilerGenericMethodIr = EachIn methods
			If candidateMethod.name.ToLower() <> operation.valueText.ToLower() Then Continue
			If candidateMethod.parameters.length <> operation.children.length - 1 Or Not operation.semanticType Or candidateMethod.returnType.CanonicalName() <> operation.semanticType.CanonicalName() Then Continue
			Local signatureMatches:Int = True
			For Local parameterIndex:Int = 0 Until candidateMethod.parameters.length
				If Not operation.children[parameterIndex + 1].semanticType Or candidateMethod.parameters[parameterIndex].semanticType.CanonicalName() <> operation.children[parameterIndex + 1].semanticType.CanonicalName() Then
					signatureMatches = False
					Exit
				End If
			Next
			If Not signatureMatches Then Continue
			If result Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericInterfaceOperationAmbiguousSpecialization(operation.valueText))]
				Return Null
			End If
			result = candidateMethod
		Next
		If Not result Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericInterfaceOperationEmittedCanonicalSlot(operation.valueText))]
		Return result
	End Function

	Function ImplementedInterfaceForOperation:TGenericSpecializationNode(typeNode:TGenericSpecializationNode, operation:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not typeNode Or Not operation Then Return Null
		Local result:TGenericSpecializationNode
		Local current:TGenericSpecializationNode = typeNode
		While current
			Local typeIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(current, diagnostics)
			If Not typeIr Then Return Null
			For Local candidate:TGenericSpecializationNode = EachIn typeIr.implementedInterfaces
				Local candidateDiagnostics:TCompilerDiagnostic[]
				Local candidateMethod:TCompilerGenericMethodIr = InterfaceOperation(candidate, operation, ir, candidateDiagnostics)
				If Not candidateMethod Then Continue
				Local declaringInterface:TGenericSpecializationNode = candidateMethod.declaringSpecialization
				If Not declaringInterface Then declaringInterface = candidate
				If result And result.key.CanonicalName() = declaringInterface.key.CanonicalName() Then Continue
				If result Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericTypeEachinOperationSuppliedImplementedInterface(operation.valueText))]
					Return Null
				End If
				result = declaringInterface
			Next
			current = typeIr.baseSpecialization
		Wend
		If Not result Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericTypeEachinOperationCanonicalImplementedInterface(operation.valueText))]
		Return result
	End Function

	Function EmitInterfaceOperation:String(interfaceNode:TGenericSpecializationNode, operation:TGenericTemplateNode, operationMethod:TCompilerGenericMethodIr, receiver:String, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap)
		Local receiverPrefix:String
		receiver = StabilizeCallReceiver(operation, receiver, receiverPrefix)
		If TGenericCTypes.EmbeddedTarget(ir) Then
			Local picoResult:String = TGenericCDeclarations.InterfaceCallHelperName(interfaceNode, operationMethod) + "((BMXEmbeddedObject *)" + receiver
			For Local index:Int = 1 Until operation.children.length
				picoResult :+ ", " + EmitCallArgument(operation.children[index], operationMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
			Next
			Return WrapStabilizedCall(picoResult + ")", receiverPrefix)
		End If
		Local result:String = "((struct " + interfaceNode.readableAbiName + "_methods *)bbObjectInterface((BBOBJECT)" + receiver + ", (BBInterface *)&" + interfaceNode.readableAbiName + "_ifc))->" + operationMethod.slotName + "((BBOBJECT)" + receiver
		For Local index:Int = 1 Until operation.children.length
			result :+ ", " + EmitCallArgument(operation.children[index], operationMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
		Next
		Return WrapStabilizedCall(result + ")", receiverPrefix)
	End Function

	Function EmitInterfaceCall:String(interfaceNode:TGenericSpecializationNode, operation:TGenericTemplateNode, operationMethod:TCompilerGenericMethodIr, receiver:String, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap)
		Local receiverPrefix:String
		receiver = StabilizeCallReceiver(operation, receiver, receiverPrefix)
		Local result:String = TGenericCDeclarations.InterfaceCallHelperName(interfaceNode, operationMethod) + "("
		If TGenericCTypes.EmbeddedTarget(ir) Then result :+ "(BMXEmbeddedObject *)" + receiver Else result :+ "(BBOBJECT)" + receiver
		For Local index:Int = 1 Until operation.children.length
			result :+ ", " + EmitCallArgument(operation.children[index], operationMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
		Next
		Return WrapStabilizedCall(result + ")", receiverPrefix)
	End Function

	Function TypeSpecialization:TGenericSpecializationNode(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		Local result:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(value, ir)
		If result And result.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_CLASS Then Return result
		Return Null
	End Function

	Function StabilizeCallReceiver:String(operation:TGenericTemplateNode, receiver:String, prefix:String Var)
		If Not operation Or Not operation.identity.Contains("materialized-receiver:") Then Return receiver
		Local temporaryName:String = TGenericCDebug.CallReceiverTemporaryName(operation)
		prefix = temporaryName + " = " + receiver + ", "
		Return temporaryName
	End Function

	Function WrapStabilizedCall:String(callExpression:String, prefix:String)
		If prefix.length Then Return "(" + prefix + callExpression + ")"
		Return callExpression
	End Function

	Function EmbeddedGenericMethodSlotIndex:Int(typeNode:TGenericSpecializationNode, genericMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not typeNode Or Not genericMethod Then Return -1
		Local typeIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(typeNode, diagnostics)
		If Not typeIr Then Return -1
		Local slotIndex:Int
		For Local candidate:TCompilerGenericMethodIr = EachIn typeIr.methods
			If candidate.isDestructor Then Continue
			If candidate.slotName = genericMethod.slotName Then Return slotIndex
			slotIndex :+ 1
		Next
		Return -1
	End Function

	Function EmbeddedGenericMethodCount:Int(typeNode:TGenericSpecializationNode, diagnostics:TCompilerDiagnostic[] Var)
		If Not typeNode Then Return 0
		Local typeIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(typeNode, diagnostics)
		If Not typeIr Then Return 0
		Local result:Int
		For Local genericMethod:TCompilerGenericMethodIr = EachIn typeIr.methods
			If Not genericMethod.isDestructor Then result :+ 1
		Next
		Return result
	End Function

	Function EmbeddedGenericMethodPointerType:String(genericMethod:TCompilerGenericMethodIr, ownerNode:TGenericSpecializationNode, ir:TCompilerGenericSpecializationIr)
		If Not genericMethod Or Not ownerNode Then Return ""
		Local parameters:String
		If Not genericMethod.isTypeFunction Then parameters = "struct " + ownerNode.readableAbiName + "_obj *"
		For Local parameter:TGenericTemplateValueParameter = EachIn genericMethod.parameters
			If parameters.length Then parameters :+ ", "
			parameters :+ TGenericCTypes.CValueDeclaration(parameter.semanticType, "", ir, parameter.passingMode)
		Next
		If Not parameters.length Then parameters = "void"
		Return TGenericCTypes.CFunctionPointerDeclaration(genericMethod.returnType, "", parameters, ir)
	End Function

	Function EmitTypeOperation:String(typeNode:TGenericSpecializationNode, operation:TGenericTemplateNode, operationMethod:TCompilerGenericMethodIr, receiver:String, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap)
		Local ownerNode:TGenericSpecializationNode = typeNode
		If operationMethod And operationMethod.declaringSpecialization Then ownerNode = operationMethod.declaringSpecialization
		Local staticOperation:Int = operation.children.length And operation.children[0].kind = TEMPLATE_NODE_BLOCK And operation.children[0].valueText = "static-type-receiver"
		If operationMethod.isStatic Or (operationMethod.isTypeFunction And staticOperation) Then
			Local staticResult:String = operationMethod.abiName + "("
			For Local index:Int = 1 Until operation.children.length
				If index > 1 Then staticResult :+ ", "
				staticResult :+ EmitCallArgument(operation.children[index], operationMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
			Next
			Return staticResult + ")"
		End If
		If IsGenericObjectHook(operationMethod) Then Return EmitOrdinaryObjectSlotOperation(operation, receiver, ir, diagnostics, ownerMethod, locals)
		Local receiverPrefix:String
		receiver = StabilizeCallReceiver(operation, receiver, receiverPrefix)
		If TGenericCTypes.EmbeddedTarget(ir) Then
			Local slotIndex:Int = EmbeddedGenericMethodSlotIndex(typeNode, operationMethod, diagnostics)
			Local methodCount:Int = EmbeddedGenericMethodCount(typeNode, diagnostics)
			Local pointerType:String = EmbeddedGenericMethodPointerType(operationMethod, ownerNode, ir)
			If slotIndex < 0 Or Not methodCount Or Not pointerType.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3058", TBccMessages.GenericEmbeddedGenericTypeOperationEmbeddedVirtualSlot(operation.valueText))]
				Return TGenericCTypes.DefaultValue(operation.semanticType, ir)
			End If
			Local picoResult:String = "((" + pointerType + ")bmx_embedded_type_methods((void *)" + receiver + ", &" + typeNode.readableAbiName + "_type, " + methodCount + ")[" + slotIndex + "])("
			If Not operationMethod.isTypeFunction Then picoResult :+ "(struct " + ownerNode.readableAbiName + "_obj *)" + receiver
			For Local index:Int = 1 Until operation.children.length
				If index > 1 Or Not operationMethod.isTypeFunction Then picoResult :+ ", "
				picoResult :+ EmitCallArgument(operation.children[index], operationMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
			Next
			Return "(" + WrapStabilizedCall(picoResult + ")", receiverPrefix) + ")"
		End If
		Local result:String = receiver + "->clas->" + operationMethod.slotName + "("
		Local receiverAbiName:String = ownerNode.readableAbiName
		If operationMethod.ordinaryOwner.length Then receiverAbiName = operationMethod.ordinaryOwner
		If Not operationMethod.isTypeFunction Then result :+ "(struct " + receiverAbiName + "_obj *)" + receiver
		For Local index:Int = 1 Until operation.children.length
			If index > 1 Or Not operationMethod.isTypeFunction Then result :+ ", "
			result :+ EmitCallArgument(operation.children[index], operationMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
		Next
		Return WrapStabilizedCall(result + ")", receiverPrefix)
	End Function

	Function EmitStructOperation:String(structNode:TGenericSpecializationNode, operation:TGenericTemplateNode, operationMethod:TCompilerGenericMethodIr, receiver:String, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap)
		If Not structNode Or Not operationMethod Then Return TGenericCTypes.DefaultValue(operation.semanticType, ir)
		Local result:String = operationMethod.abiName + "("
		If operationMethod.isStatic Or operationMethod.isTypeFunction Then
			For Local index:Int = 1 Until operation.children.length
				If index > 1 Then result :+ ", "
				result :+ EmitCallArgument(operation.children[index], operationMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
			Next
			Return result + ")"
		End If
		Local receiverPrefix:String
		receiver = StabilizeCallReceiver(operation, receiver, receiverPrefix)
		If operation.identity = "struct-null-overload" Then
			result :+ StructNullOperatorReceiver(operation.children[0], receiver, ir)
		Else
			result :+ "&(" + receiver + ")"
		End If
		For Local index:Int = 1 Until operation.children.length
			result :+ ", " + EmitCallArgument(operation.children[index], operationMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
		Next
		Return WrapStabilizedCall(result + ")", receiverPrefix)
	End Function

	Function StructNullOperatorReceiver:String(node:TGenericTemplateNode, expression:String, ir:TCompilerGenericSpecializationIr)
		Local storage:TGenericTemplateNode = node
		While storage.kind = TEMPLATE_NODE_MEMBER And storage.identity <> "ordinary-field-getter"
			If Not storage.children.length Then Return "&(" + expression + ")"
			Local owner:TGenericTemplateNode = storage.children[0]
			If Not owner.semanticType Then Exit
			If owner.semanticType.runtimeKind <> TEMPLATE_RUNTIME_STRUCT Then Return "&(" + expression + ")"
			storage = owner
		Wend
		Select storage.kind
			Case TEMPLATE_NODE_NAME, TEMPLATE_NODE_ARRAY_ELEMENT, TEMPLATE_NODE_SELF
				Return "&(" + expression + ")"
		End Select
		Return "((" + TGenericCTypes.CType(node.semanticType, ir) + "[]){ " + expression + " })"
	End Function

	Function EmitOrdinaryClassOperation:String(operation:TGenericTemplateNode, receiver:String, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, ownerMethod:TCompilerGenericMethodIr = Null, locals:TMap = Null)
		If Not operation Or operation.runtimeDispatchKind <> TEMPLATE_DISPATCH_ORDINARY_CLASS Or operation.runtimeDispatchIndex < 0 Or Not operation.children.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryObjectenumeratorOperationValidRuntimeVirtualSlotOrdinal())]
			Return ""
		End If
		Local returnType:String = TGenericCTypes.CType(operation.semanticType, ir)
		Local receiverType:String = TGenericCTypes.CType(operation.children[0].semanticType, ir)
		If Not returnType.length Or Not receiverType.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryObjectenumeratorOperationSupportedClosedAbiSignature(operation.valueText))]
			Return ""
		End If
		Local signatureParameters:String = receiverType
		For Local index:Int = 1 Until operation.children.length
			Local passingMode:Int = PARAMETER_PASS_VALUE
			If operation.children[index].kind = TEMPLATE_NODE_CONVERSION And (operation.children[index].valueText = CONVERSION_VAR_REFERENCE Or operation.children[index].valueText = CONVERSION_POINTER_TO_VAR_REFERENCE) Then passingMode = PARAMETER_PASS_VAR
			Local argumentType:String = TGenericCTypes.CValueDeclaration(operation.children[index].semanticType, "", ir, passingMode)
			If Not argumentType.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryTypeOperationArgumentSupportedClosedAbiType(operation.valueText, index))]
				Return ""
			End If
			signatureParameters :+ ", " + argumentType
		Next
		Local receiverPrefix:String
		receiver = StabilizeCallReceiver(operation, receiver, receiverPrefix)
		Local dispatchSlot:String
		If TGenericCTypes.EmbeddedTarget(ir) Then
			dispatchSlot = "bmx_embedded_type_methods((void *)" + receiver + ", 0, " + (operation.runtimeDispatchIndex + 1) + ")[" + operation.runtimeDispatchIndex + "]"
		Else
			' The concrete class descriptor can have more slots than BBClass.vfns.
			Local slotAddress:String = "(const char *)((BBObject *)" + receiver + ")->clas + offsetof(BBClass, vfns) + " + operation.runtimeDispatchIndex + " * sizeof(BBFuncPtr)"
			dispatchSlot = "*(BBFuncPtr *)memcpy((BBFuncPtr[1]){0}, " + slotAddress + ", sizeof(BBFuncPtr))"
		End If
		Local result:String = "((" + TGenericCTypes.CFunctionPointerDeclaration(operation.semanticType, "", signatureParameters, ir) + ")(" + dispatchSlot + "))((" + receiverType + ")" + receiver
		For Local index:Int = 1 Until operation.children.length
			If operation.children[index].kind = TEMPLATE_NODE_CONVERSION And (operation.children[index].valueText = CONVERSION_VAR_REFERENCE Or operation.children[index].valueText = CONVERSION_POINTER_TO_VAR_REFERENCE) Then
				Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
				parameter.semanticType = operation.children[index].semanticType
				parameter.passingMode = PARAMETER_PASS_VAR
				result :+ ", " + EmitCallArgument(operation.children[index], parameter, ir, ownerMethod, diagnostics, locals)
			Else
				result :+ ", " + EmitExpression(operation.children[index], ir, ownerMethod, diagnostics, locals)
			End If
		Next
		Return WrapStabilizedCall(result + ")", receiverPrefix)
	End Function

	Function EmitOrdinaryObjectSlotOperation:String(operation:TGenericTemplateNode, receiver:String, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, ownerMethod:TCompilerGenericMethodIr = Null, locals:TMap = Null)
		If Not operation Or Not operation.children.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryObjectOperationStableRuntimeSlotIdentity())]
			Return ""
		End If
		Local receiverNode:TGenericTemplateNode = operation.children[0]
		Local isSuper:Int = receiverNode.kind = TEMPLATE_NODE_SELF And receiverNode.valueText = "super"
		If isSuper And TGenericCTypes.EmbeddedTarget(ir) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC2029", TBccMessages.CBackendPicoObjectSuperDispatchUnsupported())]
			Return TGenericCTypes.DefaultValue(operation.semanticType, ir)
		End If
		Local receiverPrefix:String
		receiver = StabilizeCallReceiver(operation, receiver, receiverPrefix)
		Local result:String
		If TGenericCTypes.EmbeddedTarget(ir) Then
			Select operation.valueText.ToLower()
				Case "tostring"; result = "bmx_embedded_object_to_string((void *)" + receiver
				Case "compare"; result = "bmx_embedded_object_compare((void *)" + receiver
				Case "sendmessage"; result = "bmx_embedded_object_send_message((void *)" + receiver
				Case "hashcode"; result = "bmx_embedded_object_hash_code((void *)" + receiver
				Case "equals"; result = "bmx_embedded_object_equals((void *)" + receiver
			End Select
		Else
			Local slotName:String
			Select operation.valueText.ToLower()
				Case "tostring"; slotName = "ToString"
				Case "compare"; slotName = "Compare"
				Case "sendmessage"; slotName = "SendMessage"
				Case "hashcode"; slotName = "HashCode"
				Case "equals"; slotName = "Equals"
			End Select
			If slotName.length Then
				Local descriptor:String = "((BBObject *)" + receiver + ")->clas"
				If isSuper Then
					If TGenericCTypes.IsObjectType(receiverNode.semanticType) Then
						descriptor = "(&bbObjectClass)"
					Else
						descriptor = "((BBClass *)&" + receiverNode.semanticType.runtimeAbiName + ")"
					End If
				End If
				result = descriptor + "->" + slotName + "((BBOBJECT)" + receiver
			End If
		End If
		If Not result.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3059", TBccMessages.GenericOrdinaryObjectOperationSupportedRuntimeSlot(operation.valueText))]
			Return ""
		End If
		For Local index:Int = 1 Until operation.children.length
			Local argument:String = EmitExpression(operation.children[index], ir, ownerMethod, diagnostics, locals)
			If TGenericCTypes.EmbeddedTarget(ir) Then result :+ ", (void *)" + argument Else result :+ ", (BBOBJECT)" + argument
		Next
		Return WrapStabilizedCall(result + ")", receiverPrefix)
	End Function

	Function EmitOrdinaryInterfaceOperation:String(operation:TGenericTemplateNode, receiver:String, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var, ownerMethod:TCompilerGenericMethodIr = Null, locals:TMap = Null)
		If Not operation Or operation.runtimeDispatchKind <> TEMPLATE_DISPATCH_ORDINARY_CLASS Or operation.runtimeDispatchIndex < 0 Or Not operation.children.length Or Not operation.referencedSymbol Or Not operation.referencedSymbol.overloadKey.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceOperationStableDescriptorSlotIdentity())]
			Return ""
		End If
		Local returnType:String = TGenericCTypes.CType(operation.semanticType, ir)
		If Not returnType.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceOperationSupportedClosedReturnAbi(operation.valueText))]
			Return ""
		End If
		For Local index:Int = 1 Until operation.children.length
			Local argumentType:String = TGenericCTypes.CType(operation.children[index].semanticType, ir)
			If Not argumentType.length Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceOperationArgumentSupportedClosedAbiType(operation.valueText, index))]
				Return ""
			End If
		Next
		Local helperName:String = TGenericCDeclarations.OrdinaryInterfaceHelperName(operation)
		If Not helperName.length Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3057", TBccMessages.GenericOrdinaryInterfaceOperationDeterministicCallHelperIdentity(operation.valueText))]
			Return ""
		End If
		Local receiverPrefix:String
		receiver = StabilizeCallReceiver(operation, receiver, receiverPrefix)
		Local receiverType:String = "BBOBJECT"
		If TGenericCTypes.EmbeddedTarget(ir) Then receiverType = "BMXEmbeddedObject *"
		Local result:String = helperName + "((" + receiverType + ")" + receiver
		For Local index:Int = 1 Until operation.children.length
			If operation.children[index].kind = TEMPLATE_NODE_CONVERSION And (operation.children[index].valueText = CONVERSION_VAR_REFERENCE Or operation.children[index].valueText = CONVERSION_POINTER_TO_VAR_REFERENCE) Then
				Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
				parameter.semanticType = operation.children[index].semanticType
				parameter.passingMode = PARAMETER_PASS_VAR
				result :+ ", " + EmitCallArgument(operation.children[index], parameter, ir, ownerMethod, diagnostics, locals)
			Else
				result :+ ", " + EmitExpression(operation.children[index], ir, ownerMethod, diagnostics, locals)
			End If
		Next
		Return WrapStabilizedCall(result + ")", receiverPrefix)
	End Function

	Function DebugManagedValue:String(result:String, value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		If Not ir Or Not ir.specialization Or Not ir.specialization.debugInstrumentation Or Not value Then Return result
		If TGenericCTypes.EmbeddedTarget(ir) Then
			If value.kind = TEMPLATE_TYPE_ARRAY Then Return result
			If value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = "string" Then Return result
			If TGenericCTypes.ManagedReferenceType(value, ir) Then Return "((" + TGenericCTypes.CType(value, ir) + ")bmx_embedded_object_assert((void *)" + result + "))"
		End If
		If value.kind = TEMPLATE_TYPE_ARRAY Then Return "bbManagedArrayAssert((BBARRAY)" + result + ")"
		If value.kind = TEMPLATE_TYPE_BUILTIN And value.symbolName.ToLower() = "string" Then Return "bbManagedStringAssert((BBSTRING)" + result + ")"
		If TGenericCTypes.ManagedReferenceType(value, ir) Then Return "((" + TGenericCTypes.CType(value, ir) + ")bbManagedObjectAssert((BBOBJECT)" + result + "))"
		Return result
	End Function

	Function TruthTypeSupported:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		Return TGenericSpecializationSupport.ScalarNumericType(value) Or (value And value.kind = TEMPLATE_TYPE_POINTER) Or TGenericCTypes.ManagedReferenceType(value, ir)
	End Function

	Function IteratorElementTypeSupported:Int(value:TTemplateTypeReference, ir:TCompilerGenericSpecializationIr)
		Return TCompilerGenericSpecializationLowerer.SupportedType(value, ir)
	End Function

	Function EmitConditionExpression:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap)
		Local result:String = EmitExpression(node, ir, ownerMethod, diagnostics, locals)
		If node And node.semanticType Then
			result = DebugManagedValue(result, node.semanticType, ir)
			If TGenericCTypes.EmbeddedTarget(ir) Then
				If node.semanticType.kind = TEMPLATE_TYPE_ARRAY Then Return "(" + result + " != &bmx_embedded_empty_array)"
				If node.semanticType.kind = TEMPLATE_TYPE_BUILTIN And node.semanticType.symbolName.ToLower() = "string" Then Return "(" + result + " != &bmx_embedded_empty_string)"
				If TGenericCTypes.ManagedReferenceType(node.semanticType, ir) And Not TGenericSpecializationSupport.ScalarNumericType(node.semanticType) Then Return "((void *)" + result + " != (void *)&bmx_embedded_null_object)"
			End If
			If node.semanticType.kind = TEMPLATE_TYPE_ARRAY Then Return "(" + result + " != &bbEmptyArray)"
			If node.semanticType.kind = TEMPLATE_TYPE_BUILTIN And node.semanticType.symbolName.ToLower() = "string" Then Return "(" + result + " != &bbEmptyString)"
			If TGenericCTypes.ManagedReferenceType(node.semanticType, ir) And Not TGenericSpecializationSupport.ScalarNumericType(node.semanticType) Then Return "((BBOBJECT)" + result + " != (BBOBJECT)&bbNullObject)"
		End If
		If result.StartsWith("(") And result.EndsWith(")") Then Return result
		Return "(" + result + ")"
	End Function

	Function CloneLocals:TMap(source:TMap)
		Local result:TMap = New TMap
		If Not source Then Return result
		For Local key:Object = EachIn source.Keys()
			result.Insert(key, source.ValueForKey(key))
		Next
		Return result
	End Function

	Function EmitExpression:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap = Null)
		If Not node Then Return "0"
		Select node.kind
			Case TEMPLATE_NODE_FUNCTION_LITERAL
				Local literalRoutine:TCompilerGenericMethodIr = TGenericCClosures.ClosureLiteralIr(ownerMethod, node, ir, diagnostics)
				If Not literalRoutine Then Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				If Not literalRoutine.isClosureInvoke Then Return "(&" + literalRoutine.abiName + ")"
				If literalRoutine.closureCaptures.length Then
					Local literalEnvironment:TCompilerGenericClosureEnvironmentIr = TGenericCClosures.ClosureEnvironmentForCaptures(ownerMethod, literalRoutine.closureCaptures)
					If Not literalEnvironment Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC1243", TBccMessages.GenericCapturingClosureLiteralSpecializationOwnedEnvironment())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local boundReceiver:TGenericTemplateNode = TGenericCClosures.BoundMethodReceiverCaptureNode(node)
					If boundReceiver Then Return literalRoutine.abiName + "_bind(" + EmitExpression(boundReceiver.children[0], ir, ownerMethod, diagnostics, locals) + ", " + literalEnvironment.localName + ")"
					Return literalEnvironment.abiName + "_closure_new((BBFuncPtr)&" + literalRoutine.abiName + ", (BBOBJECT)" + literalEnvironment.localName + ")"
				End If
				Return "(&" + literalRoutine.abiName + "_value)"
			Case TEMPLATE_NODE_NAME
				If TGenericSpecializationSupport.IsRoutineGlobal(node) Then Return TGenericCClosures.RoutineGlobalStorageName(node)
				If node.identity = "generic-routine-callable-reference" Then
					Local routineTarget:TGenericSpecializationNode = TGenericCTypes.ReferencedRoutineCall(node, ir)
					If routineTarget Then Return routineTarget.readableAbiName
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3027", TBccMessages.GenericRoutineReferenceCanonicalReferencedSpecialization(node.valueText))]
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				If node.identity = "specialization-static" Then
					Local staticField:TCompilerGenericFieldIr = StaticFieldForNode(node, ir, diagnostics)
					If staticField Then Return staticField.abiName
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3025", TBccMessages.GenericSpecializationBodyRefersUnknownStaticMember(node.valueText))]
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				If node.identity = "ordinary-global" Then
					Local specializationStatic:TCompilerGenericFieldIr = TGenericCDeclarations.StaticFieldForUnqualifiedOrdinaryGlobal(node, ir)
					If specializationStatic Then Return specializationStatic.abiName
					If node.referencedSymbol And node.referencedSymbol.overloadKey.length Then Return node.referencedSymbol.overloadKey
				End If
				If node.identity = "ordinary-callable-reference" And node.referencedSymbol And node.referencedSymbol.overloadKey.length Then Return node.referencedSymbol.overloadKey
				If locals And locals.Contains(node.valueText.ToLower()) Then Return String(locals.ValueForKey(node.valueText.ToLower()))
				For Local parameter:TGenericTemplateValueParameter = EachIn ownerMethod.parameters
					If parameter.name.ToLower() = node.valueText.ToLower() Then
						Local parameterName:String = TCompilerAbiNamer.Sanitize(parameter.name)
						If parameter.passingMode = PARAMETER_PASS_VAR Then Return "(*" + parameterName + ")"
						Return parameterName
					End If
				Next
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3025", TBccMessages.GenericSpecializationBodyRefersUnknownParameterLocal(node.valueText))]
			Case TEMPLATE_NODE_SELF
				Local receiverType:String = TGenericCTypes.CType(node.semanticType, ir)
				If ownerMethod And ownerMethod.isIteratorRoutine And ownerMethod.iteratorSelfExpression.length Then Return "((" + receiverType + ")" + ownerMethod.iteratorSelfExpression + ")"
				Local capturedSelf:TCompilerGenericClosureCaptureIr = TGenericCClosures.ClosureCaptureForName(ownerMethod, "Self")
				If capturedSelf Then Return "((" + receiverType + ")" + TGenericCClosures.ClosureCaptureExpression(ownerMethod, capturedSelf) + ")"
				If Not receiverType.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3061", TBccMessages.GenericReceiverCanonicalAbi(node.valueText))]
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				If ownerMethod And ownerMethod.receiverIsStruct Then Return "(*((" + receiverType + " *)self))"
				Return "((" + receiverType + ")self)"
			Case TEMPLATE_NODE_MEMBER
				If node.identity = "ordinary-field-getter" And node.children.length = 1 And node.referencedSymbol And node.referencedSymbol.overloadKey.length Then
					Local receiver:String = EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals)
					Return node.referencedSymbol.overloadKey + "((BBOBJECT)" + DebugManagedValue(receiver, node.children[0].semanticType, ir) + ")"
				End If
				If node.children.length = 1 Then
					Local memberReceiver:TGenericTemplateNode = node.children[0]
					Local receiverExpression:String = EmitExpression(memberReceiver, ir, ownerMethod, diagnostics, locals)
					If node.identity = "ordinary-field-address" And Not TGenericCTypes.EmbeddedTarget(ir) Then
						Local accessor:String = TCompilerAbiNamer.FieldAddressAbiName(node.referencedSymbol.overloadKey)
						Local fieldPointerType:String = TGenericCTypes.CValueDeclaration(node.semanticType, "", ir, PARAMETER_PASS_VAR)
						Return "(*(" + fieldPointerType + ")" + accessor + "((BBOBJECT)" + DebugManagedValue(receiverExpression, memberReceiver.semanticType, ir) + "))"
					End If
					Local receiverNode:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(memberReceiver.semanticType, ir)
					Local receiverFieldName:String
					Local receiverIsStruct:Int
					If receiverNode Then
						Local memberReceiverIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(receiverNode, diagnostics)
						If memberReceiverIr Then
							receiverIsStruct = receiverNode.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT
							For Local receiverField:TCompilerGenericFieldIr = EachIn memberReceiverIr.fields
								If FieldMatchesNode(receiverField, node) Then
									receiverFieldName = receiverField.abiName
									Exit
								End If
							Next
						End If
					Else If memberReceiver.semanticType And memberReceiver.semanticType.runtimeAbiName.length Then
						receiverIsStruct = memberReceiver.semanticType.runtimeKind = TEMPLATE_RUNTIME_STRUCT
						If node.identity = "ordinary-field-address" Or node.identity = "ordinary-field-member" Then
							receiverFieldName = node.referencedSymbol.overloadKey
						Else
							receiverFieldName = TCompilerAbiNamer.FieldName(memberReceiver.semanticType.runtimeAbiName, node.valueText)
						End If
					End If
					If receiverFieldName.length Then
						If receiverIsStruct Then Return "(" + receiverExpression + ")." + receiverFieldName
						Return "(" + receiverExpression + ")->" + receiverFieldName
					End If
				End If
				For Local irField:TCompilerGenericFieldIr = EachIn ir.fields
					If FieldMatchesNode(irField, node) Then Return TGenericCClosures.ClosureSelfExpression(ownerMethod) + "->" + irField.abiName
				Next
				For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
					If staticField.name.ToLower() = node.valueText.ToLower() Then Return staticField.abiName
				Next
				If ir.isRoutine And ownerMethod And ownerMethod.receiverType Then
					Local receiverNode:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(ownerMethod.receiverType, ir)
					Local receiverIr:TCompilerGenericSpecializationIr
					If receiverNode Then receiverIr = TCompilerGenericSpecializationLowerer.Lower(receiverNode, diagnostics)
					If receiverIr Then
						For Local receiverField:TCompilerGenericFieldIr = EachIn receiverIr.fields
							If FieldMatchesNode(receiverField, node) Then Return TGenericCClosures.ClosureSelfExpression(ownerMethod) + "->" + receiverField.abiName
						Next
					End If
					If ownerMethod.receiverType.runtimeKind <> TEMPLATE_RUNTIME_NONE Then
						For Local ownerField:TGenericTemplateMember = EachIn ir.specialization.artifact.containingFields
							Local matchesField:Int
							If node.referencedSymbol Then
								matchesField = ownerField.identity = "field:" + node.referencedSymbol.StableName()
							Else
								matchesField = ownerField.name.ToLower() = node.valueText.ToLower()
							End If
							If matchesField Then
								Local fieldLinkageName:String = ownerField.linkageName
								If Not fieldLinkageName.length Then fieldLinkageName = TCompilerAbiNamer.FieldName(ownerMethod.receiverType.runtimeAbiName, ownerField.name)
								Return TGenericCClosures.ClosureSelfExpression(ownerMethod) + "->" + fieldLinkageName
							End If
						Next
					End If
				End If
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3025", TBccMessages.GenericSpecializationBodyRefersUnknownField(node.valueText))]
			Case TEMPLATE_NODE_ARRAY_LENGTH
				If node.children.length = 1 And TGenericCTypes.StringTemplateType(node.children[0].semanticType) Then
					Return "(" + DebugManagedValue(EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals), node.children[0].semanticType, ir) + "->length)"
				End If
				If node.children.length <> 1 Or Not TCompilerGenericSpecializationLowerer.SupportedManagedArrayType(node.children[0].semanticType, ir) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericLengthRequiresStringClosedDimensionalArrayReceiver())]
					Return "0"
				End If
				If TGenericCTypes.EmbeddedTarget(ir) Then Return "(" + DebugManagedValue(EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals), node.children[0].semanticType, ir) + "->length)"
				Return "(" + DebugManagedValue(EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals), node.children[0].semanticType, ir) + "->scales[0])"
			Case TEMPLATE_NODE_ARRAY_ELEMENT
				If node.children.length < 2 Or Not node.children[0].semanticType Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericArrayElementAccessRequiresClosedReceiverIntegralIndexes())]
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				If node.children[0].semanticType.kind = TEMPLATE_TYPE_POINTER Then
					Local pointerType:TTemplateTypeReference = node.children[0].semanticType
					If node.children.length <> 2 Or Not pointerType.elementType Or TGenericCTypes.VoidType(pointerType.elementType) Or Not TCompilerGenericSpecializationLowerer.SupportedPointerType(pointerType) Or Not TGenericCTypes.ScalarIntegralType(node.children[1].semanticType) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericRawPointerElementAccessRequiresIntegralIndexSupportedNon())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local pointerReceiver:String = EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals)
					Local pointerIndex:String = EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals)
					Local pointerElementType:String = TGenericCTypes.CType(pointerType.elementType, ir)
					If ir.specialization.debugInstrumentation Then
						Return "(*((" + pointerElementType + " *)bmx_generic_debug_pointer_element((void *)(" + pointerReceiver + "), (ptrdiff_t)(" + pointerIndex + "), sizeof(" + pointerElementType + "))))"
					End If
					Return "(((" + pointerElementType + " *)(" + pointerReceiver + "))[" + pointerIndex + "])"
				End If
				If TGenericCTypes.StringTemplateType(node.children[0].semanticType) Then
					If node.children.length <> 2 Or Not TGenericCTypes.ScalarIntegralType(node.children[1].semanticType) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericStringElementAccessRequiresIntegralIndex())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local stringReceiver:String = DebugManagedValue(EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals), node.children[0].semanticType, ir)
					Local stringIndex:String = EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals)
					Local stringIndexType:String = "BBUINT"
					If TGenericCTypes.EmbeddedTarget(ir) Then stringIndexType = "uint32_t"
					If ir.specialization.debugInstrumentation Then
						Local stringType:String = TGenericCTypes.CType(node.children[0].semanticType, ir)
						Local integerType:String = TGenericCTypes.CType(node.children[1].semanticType, ir)
						Return "({ " + stringType + " bmx_string_value = " + stringReceiver + "; " + integerType + " bmx_string_index = " + stringIndex + "; if (bmx_string_index < 0 || bmx_string_index >= bmx_string_value->length) brl_blitz_ArrayBoundsError(); bmx_string_value->buf[(" + stringIndexType + ")bmx_string_index]; })"
					End If
					Return "(" + stringReceiver + "->buf[(" + stringIndexType + ")(" + stringIndex + ")])"
				End If
				If node.children[0].semanticType.kind = TEMPLATE_TYPE_STATIC_ARRAY Then
					If node.children.length <> 2 Or Not TCompilerGenericSpecializationLowerer.SupportedStaticArrayType(node.children[0].semanticType, ir) Or Not TGenericCTypes.ScalarIntegralType(node.children[1].semanticType) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericStaticarrayElementAccessRequiresIntegralIndex())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Return EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + "[" + EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + "]"
				End If
				If Not TCompilerGenericSpecializationLowerer.SupportedManagedArrayType(node.children[0].semanticType, ir) Or node.children.length <> node.children[0].semanticType.rank + 1 Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericManagedArrayElementAccessIndexCountNotMatchClosed())]
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				For Local indexNodeIndex:Int = 1 Until node.children.length
					If Not TGenericCTypes.ScalarIntegralType(node.children[indexNodeIndex].semanticType) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericManagedArrayElementAccessRequiresIntegralIndexes())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
				Next
				Local arrayElementType:String = TGenericCTypes.CType(node.semanticType, ir)
				If Not arrayElementType.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericManagedArrayElementClosedCAbi())]
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				If node.children[0].semanticType.rank = 1 And Not node.identity.StartsWith("materialized-receiver") Then
					If TGenericCTypes.EmbeddedTarget(ir) Then Return "*((" + arrayElementType + " *)bmx_embedded_array_element(" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ", (int32_t)(" + EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + "), (uint32_t)sizeof(" + arrayElementType + ")))"
					Return "((" + arrayElementType + "*)BBARRAYDATA(" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ", 1))[" + EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + "]"
				End If
				If TGenericCTypes.EmbeddedTarget(ir) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericEmbeddedGenericManagedArrayElementAccessRequiresDimension())]
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				Local arrayReceiver:String = EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals)
				Local receiverPrefix:String
				If node.identity.StartsWith("materialized-receiver") Then
					Local receiverTemporary:String = TGenericCDebug.ArrayReceiverTemporaryName(node)
					receiverPrefix = receiverTemporary + " = " + arrayReceiver + ", "
					arrayReceiver = receiverTemporary
				End If
				Local linearIndex:String
				For Local dimensionIndex:Int = 1 Until node.children.length
					If linearIndex.length Then linearIndex :+ " + "
					Local indexValue:String = EmitExpression(node.children[dimensionIndex], ir, ownerMethod, diagnostics, locals)
					If dimensionIndex < node.children.length - 1 Then linearIndex :+ "((" + indexValue + ") * " + arrayReceiver + "->scales[" + dimensionIndex + "])" Else linearIndex :+ "(" + indexValue + ")"
				Next
				Local element:String = "((" + arrayElementType + "*)BBARRAYDATA(" + arrayReceiver + ", 1))[" + linearIndex + "]"
				If receiverPrefix.length Then Return "(*(" + receiverPrefix + "&(" + element + ")))"
				Return "(" + element + ")"
			Case TEMPLATE_NODE_ARRAY_SLICE
				If node.children.length = 3 And TGenericCTypes.StringTemplateType(node.children[0].semanticType) Then
					If Not TGenericCTypes.ScalarIntegralType(node.children[1].semanticType) Or Not TGenericCTypes.ScalarIntegralType(node.children[2].semanticType) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3064", TBccMessages.GenericStringSliceRequiresIntegralLowerUpperBounds())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local stringSliceReceiver:String = DebugManagedValue(EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals), node.children[0].semanticType, ir)
					Local stringSlicePrefix:String
					If node.identity.StartsWith("materialized-receiver") Then
						Local stringSliceTemporary:String = TGenericCDebug.ArrayReceiverTemporaryName(node)
						stringSlicePrefix = stringSliceTemporary + " = " + stringSliceReceiver + ", "
						stringSliceReceiver = stringSliceTemporary
					End If
					Local stringLower:String = EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals)
					If node.valueText.Contains("lower-from-end") Then stringLower = "(" + stringSliceReceiver + "->length - (" + stringLower + "))"
					Local stringUpper:String
					If node.valueText.Contains("upper-omitted") Then
						stringUpper = stringSliceReceiver + "->length"
					Else
						stringUpper = EmitExpression(node.children[2], ir, ownerMethod, diagnostics, locals)
						If node.valueText.Contains("upper-from-end") Then stringUpper = "(" + stringSliceReceiver + "->length - (" + stringUpper + "))"
					End If
					Local stringSliceCall:String
					If TGenericCTypes.EmbeddedTarget(ir) Then stringSliceCall = "bmx_embedded_string_slice(" + stringSliceReceiver + ", " + stringLower + ", " + stringUpper + ")" Else stringSliceCall = "bbStringSlice(" + stringSliceReceiver + ", " + stringLower + ", " + stringUpper + ")"
					If stringSlicePrefix.length Then Return "(" + stringSlicePrefix + stringSliceCall + ")"
					Return stringSliceCall
				End If
				If node.children.length <> 3 Or Not TCompilerGenericSpecializationLowerer.SupportedManagedArrayType(node.children[0].semanticType, ir) Or Not TGenericCTypes.ScalarIntegralType(node.children[1].semanticType) Or Not TGenericCTypes.ScalarIntegralType(node.children[2].semanticType) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3064", TBccMessages.GenericManagedArraySliceRequiresClosedDimensionalArrayReceiverIntegral())]
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				Local sliceReceiver:String = DebugManagedValue(EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals), node.children[0].semanticType, ir)
				Local slicePrefix:String
				If node.identity.StartsWith("materialized-receiver") Then
					Local sliceTemporary:String = TGenericCDebug.ArrayReceiverTemporaryName(node)
					slicePrefix = sliceTemporary + " = " + sliceReceiver + ", "
					sliceReceiver = sliceTemporary
				End If
				Local sliceUpper:String
				If node.children[2].kind = TEMPLATE_NODE_ARRAY_LENGTH Then
					If TGenericCTypes.EmbeddedTarget(ir) Then sliceUpper = "(" + sliceReceiver + "->length)" Else sliceUpper = "(" + sliceReceiver + "->scales[0])"
				Else
					sliceUpper = EmitExpression(node.children[2], ir, ownerMethod, diagnostics, locals)
				End If
				If TGenericCTypes.EmbeddedTarget(ir) Then
					Local sliceElement:TTemplateTypeReference = node.children[0].semanticType.elementType
					Local picoSlice:String = "bmx_embedded_array_slice(" + sliceReceiver + ", " + EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + ", " + sliceUpper + ", (uint32_t)sizeof(" + TGenericCTypes.CType(sliceElement, ir) + "), " + TGenericCTypes.EmbeddedGenericArrayElementKind(sliceElement, ir) + ", " + EmbeddedGenericArrayInitializer(sliceElement, ir) + ", " + TGenericCDebug.EmbeddedGenericValueDescriptor(sliceElement, ir) + ")"
					If slicePrefix.length Then Return "(" + slicePrefix + picoSlice + ")"
					Return picoSlice
				End If
				If node.children[0].semanticType.elementType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
					Local structSlice:String = "bbArraySliceStruct_" + TGenericCTypes.StructAbiName(node.children[0].semanticType.elementType, ir) + "(" + sliceReceiver + ", " + EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + ", " + sliceUpper + ")"
					If slicePrefix.length Then Return "(" + slicePrefix + structSlice + ")"
					Return structSlice
				End If
				Local sliceEncoding:String = TGenericCTypes.ArrayElementEncoding(node.children[0].semanticType.elementType, ir)
				If Not sliceEncoding.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3064", TBccMessages.GenericManagedArraySliceElementRuntimeEncoding())]
					Return "&bbEmptyArray"
				End If
				Local ordinarySlice:String = "bbArraySlice(~q" + sliceEncoding + "~q, " + sliceReceiver + ", " + EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + ", " + sliceUpper + ")"
				If slicePrefix.length Then Return "(" + slicePrefix + ordinarySlice + ")"
				Return ordinarySlice
				Case TEMPLATE_NODE_ARRAY_LITERAL
				If Not TCompilerGenericSpecializationLowerer.SupportedManagedArrayType(node.semanticType, ir) Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3070", TBccMessages.GenericManagedArrayLiteralRequiresClosedSupportedDimensionalElementAbi())]
					Return "&bbEmptyArray"
				End If
					If Not node.children.length Then
						If TGenericCTypes.EmbeddedTarget(ir) Then Return "&bmx_embedded_empty_array"
						Return "&bbEmptyArray"
					End If
				Local elementEncoding:String = TGenericCTypes.ArrayElementEncoding(node.semanticType.elementType, ir)
				Local elementType:String = TGenericCTypes.CType(node.semanticType.elementType, ir)
				If Not elementEncoding.length Or Not elementType.length Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3070", TBccMessages.GenericManagedArrayLiteralElementRuntimeEncoding())]
					Return "&bbEmptyArray"
				End If
				Local temporaryName:String = TGenericCDebug.ArrayLiteralTemporaryName(node)
					Local allocation:String
					If TGenericCTypes.EmbeddedTarget(ir) Then
						allocation = "bmx_embedded_array_new_1d(" + node.children.length + ", (uint32_t)sizeof(" + elementType + "), " + TGenericCTypes.EmbeddedGenericArrayElementKind(node.semanticType.elementType, ir) + ", " + EmbeddedGenericArrayInitializer(node.semanticType.elementType, ir) + ", " + TGenericCDebug.EmbeddedGenericValueDescriptor(node.semanticType.elementType, ir) + ")"
					Else If node.semanticType.elementType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
						allocation = "bbArrayNew1DStruct_" + TGenericCTypes.StructAbiName(node.semanticType.elementType, ir) + "(" + node.children.length + ")"
				Else If node.semanticType.elementType.runtimeKind = TEMPLATE_RUNTIME_ENUM Then
					allocation = "bbArrayNew1DEnum(~q" + elementEncoding + "~q, " + node.children.length + ", " + node.semanticType.elementType.runtimeAbiName + "_BBEnum_impl)"
				Else
					allocation = "bbArrayNew1D(~q" + elementEncoding + "~q, " + node.children.length + ")"
				End If
				Local arrayLiteral:String = "(" + temporaryName + " = " + allocation
				For Local index:Int = 0 Until node.children.length
						If TGenericCTypes.EmbeddedTarget(ir) Then
							arrayLiteral :+ ", ((" + elementType + "*)bmx_embedded_array_data(" + temporaryName + "))[" + index + "] = " + EmitExpression(node.children[index], ir, ownerMethod, diagnostics, locals)
						Else
							arrayLiteral :+ ", ((" + elementType + "*)BBARRAYDATA(" + temporaryName + ", 1))[" + index + "] = " + EmitExpression(node.children[index], ir, ownerMethod, diagnostics, locals)
						End If
				Next
				Return arrayLiteral + ", " + temporaryName + ")"
			Case TEMPLATE_NODE_LITERAL
				If node.valueText.ToLower() = "true" Then Return "1"
				If node.valueText.ToLower() = "false" Then Return "0"
				If node.valueText.ToLower() = "null" Then Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				If node.identity = "string-code-units" Then Return TGenericCTypes.EmitStringCodeUnits(node.valueText, ir)
				If node.valueText.StartsWith("$") Then Return "0x" + node.valueText[1..]
				Return node.valueText
			Case TEMPLATE_NODE_OPERATOR
				If node.valueText = "struct-hash" And node.children.length = 1 Then
					Local structTag:String = TGenericCTypes.StructAbiName(node.children[0].semanticType, ir)
					If structTag.length Then Return TCompilerStructComparison.HashName(structTag) + "(" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ")"
				End If
				If node.children.length = 1 Then
					If node.identity = "type-measure" Then
						Local measuredCType:String = TGenericCTypes.CType(node.children[0].semanticType, ir)
						If Not measuredCType.length Or measuredCType = "void" Then
							Local measuredName:String = "<unknown>"
							If node.children[0].semanticType Then measuredName = node.children[0].semanticType.CanonicalName()
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3047", TBccMessages.GenericRequiresClosedTypeSupportedCAbiReceived(node.valueText, measuredName))]
							Return TGenericCTypes.DefaultValue(node.semanticType, ir)
						End If
						If node.valueText.ToLower() = "sizeof" Then Return "(sizeof(" + measuredCType + "))"
						If node.valueText.ToLower() = "alignof" Then Return "(__alignof__(" + measuredCType + "))"
					End If
					If Not TGenericCTypes.UnaryOperandsSupported(node.valueText, node.children[0].semanticType) And Not (node.valueText.ToLower() = "not" And TruthTypeSupported(node.children[0].semanticType, ir)) Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3047", TBccMessages.GenericUnaryOperatorRequiresClosedScalarNumericOperand(node.valueText))]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					If node.valueText.ToLower() = "not" And TruthTypeSupported(node.children[0].semanticType, ir) Then Return "(!" + EmitConditionExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ")"
					Local unaryOperator:String = TGenericCTypes.CUnaryOperator(node.valueText)
					If unaryOperator.length Then Return "(" + unaryOperator + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ")"
				Else If node.children.length = 2 Then
					Local structOperand:Int = TGenericCTypes.StructNullOperand(node)
					If structOperand >= 0 Then Return "((void)(" + EmitExpression(node.children[structOperand], ir, ownerMethod, diagnostics, locals) + "), " + String(Int(node.valueText = "<>")) + ")"
					Local stringConcatenation:Int = node.valueText = "+" And TGenericCTypes.StringTemplateType(node.semanticType) And TGenericCTypes.StringConcatOperandSupported(node.children[0].semanticType) And TGenericCTypes.StringConcatOperandSupported(node.children[1].semanticType)
					Local arrayConcatenation:Int = node.valueText = "+" And node.semanticType And node.children[0].semanticType And node.children[1].semanticType And node.semanticType.kind = TEMPLATE_TYPE_ARRAY And node.semanticType.rank = 1 And node.semanticType.CanonicalName() = node.children[0].semanticType.CanonicalName() And node.semanticType.CanonicalName() = node.children[1].semanticType.CanonicalName() And TCompilerGenericSpecializationLowerer.SupportedManagedArrayType(node.semanticType, ir)
					Local logicalTruthOperands:Int = (node.valueText.ToLower() = "and" Or node.valueText.ToLower() = "or") And TruthTypeSupported(node.children[0].semanticType, ir) And TruthTypeSupported(node.children[1].semanticType, ir)
					Local structTag:String = TGenericCTypes.StructComparisonTag(node, ir)
					If Not TGenericCTypes.BinaryOperandsSupported(node.valueText, node.children[0].semanticType, node.children[1].semanticType, ir) And Not logicalTruthOperands And Not stringConcatenation And Not arrayConcatenation And Not structTag.length Then
						Local leftName:String = "<unknown>"
						Local rightName:String = "<unknown>"
						If node.children[0].semanticType Then leftName = node.children[0].semanticType.CanonicalName()
						If node.children[1].semanticType Then rightName = node.children[1].semanticType.CanonicalName()
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3047", TBccMessages.GenericBinaryOperatorRequiresSupportedClosedOperandsReceived(node.valueText, leftName, rightName))]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					If stringConcatenation Then
						If TGenericCTypes.EmbeddedTarget(ir) Then
							If TGenericCDeclarations.EmbeddedStringConcatOperandAllocates(node.children[0]) Or TGenericCDeclarations.EmbeddedStringConcatOperandAllocates(node.children[1]) Then Return EmitEmbeddedSequencedStringConcat(node, ir, ownerMethod, diagnostics, locals)
							Return "bmx_embedded_string_concat(" + EmitStringConcatOperand(node.children[0], ir, ownerMethod, diagnostics, locals) + ", " + EmitStringConcatOperand(node.children[1], ir, ownerMethod, diagnostics, locals) + ")"
						End If
						Return "bbStringConcat(" + EmitStringConcatOperand(node.children[0], ir, ownerMethod, diagnostics, locals) + ", " + EmitStringConcatOperand(node.children[1], ir, ownerMethod, diagnostics, locals) + ")"
					End If
					If arrayConcatenation Then
						Local elementEncoding:String = TGenericCTypes.ArrayElementEncoding(node.semanticType.elementType, ir)
						If Not elementEncoding.length Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3047", TBccMessages.GenericArrayConcatenationElementTypeRuntimeEncoding())]
							Return TGenericCTypes.DefaultValue(node.semanticType, ir)
						End If
							If TGenericCTypes.EmbeddedTarget(ir) Then
								Local concatTemporary:String = TGenericCDebug.ArrayConcatTemporaryName(node)
								Return "((" + concatTemporary + " = " + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + "), bmx_embedded_array_concat(" + concatTemporary + ", " + EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + "))"
							End If
							Return "bbArrayConcat(~q" + elementEncoding + "~q, " + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ", " + EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + ")"
					End If
					If structTag.length Then
						Return TCompilerStructComparison.HelperName(structTag, node.valueText = "struct-compare", node.valueText = "<>") + "(" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ", " + EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + ")"
					End If
					Local binaryOperator:String = TGenericCTypes.CBinaryOperator(node.valueText)
					If binaryOperator.length Then
						If logicalTruthOperands Then Return "(" + EmitConditionExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + " " + binaryOperator + " " + EmitConditionExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + ")"
						Local leftExpression:String = EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals)
						Local rightExpression:String = EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals)
						Local leftType:TTemplateTypeReference = node.children[0].semanticType
						Local rightType:TTemplateTypeReference = node.children[1].semanticType
						If TGenericCTypes.IsNullType(leftType) And TGenericCTypes.ManagedReferenceType(rightType, ir) Then leftExpression = TGenericCTypes.NullValueForType(rightType, ir)
						If TGenericCTypes.IsNullType(rightType) And TGenericCTypes.ManagedReferenceType(leftType, ir) Then rightExpression = TGenericCTypes.NullValueForType(leftType, ir)
						Local leftString:Int = TGenericCTypes.StringTemplateType(leftType)
						Local rightString:Int = TGenericCTypes.StringTemplateType(rightType)
						If leftString Or rightString Then
							If TGenericCTypes.EmbeddedTarget(ir) Then
								If node.valueText = "=" Then Return "(bmx_embedded_string_equals(" + leftExpression + ", " + rightExpression + ") != 0)"
								If node.valueText = "<>" Then Return "(bmx_embedded_string_equals(" + leftExpression + ", " + rightExpression + ") == 0)"
								Return "(bmx_embedded_string_compare(" + leftExpression + ", " + rightExpression + ") " + binaryOperator + " 0)"
							End If
							If node.valueText = "=" Then Return "(bbStringEquals(" + leftExpression + ", " + rightExpression + ") == 1)"
							If node.valueText = "<>" Then Return "(bbStringEquals(" + leftExpression + ", " + rightExpression + ") != 1)"
							Return "(bbStringCompare(" + leftExpression + ", " + rightExpression + ") " + binaryOperator + " 0)"
						End If
						If node.valueText = "=" Or node.valueText = "<>" Then
							If TGenericCTypes.ManagedReferenceType(leftType, ir) And TGenericCTypes.ManagedReferenceType(rightType, ir) And TGenericCTypes.CType(leftType, ir) <> TGenericCTypes.CType(rightType, ir) Then
								' Interface and class references can point to the same object with different C types.
								Return "((void *)(" + leftExpression + ") " + binaryOperator + " (void *)(" + rightExpression + "))"
							End If
						End If
						Return "(" + leftExpression + " " + binaryOperator + " " + rightExpression + ")"
					End If
				End If
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3047", TBccMessages.GenericIntrinsicOperatorScalarC99Lowering(node.valueText))]
			Case TEMPLATE_NODE_CONVERSION
				If node.children.length = 1 And TGenericCTypes.StringTemplateType(node.semanticType) And TGenericSpecializationSupport.ScalarNumericType(node.children[0].semanticType) Then
					Return TGenericCTypes.NumericToString(EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals), node.children[0].semanticType, diagnostics, ir)
				End If
				If node.children.length = 1 And TGenericSpecializationSupport.ScalarNumericType(node.semanticType) And TGenericSpecializationSupport.ScalarNumericType(node.children[0].semanticType) Then
					Return "((" + TGenericCTypes.CType(node.semanticType, ir) + ")" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ")"
				End If
				If node.children.length = 1 And TGenericCTypes.ScalarIntegralType(node.semanticType) And node.children[0].semanticType And node.children[0].semanticType.runtimeKind = TEMPLATE_RUNTIME_ENUM Then
					Return "((" + TGenericCTypes.CType(node.semanticType, ir) + ")" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ")"
				End If
				If node.children.length = 1 And node.semanticType And node.semanticType.runtimeKind = TEMPLATE_RUNTIME_ENUM And TGenericCTypes.ScalarIntegralType(node.children[0].semanticType) Then
					Return "((" + TGenericCTypes.CType(node.semanticType, ir) + ")" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ")"
				End If
				If node.children.length = 1 And TGenericCTypes.IsNullType(node.children[0].semanticType) And TGenericSpecializationSupport.ScalarNumericType(node.semanticType) Then
					Return "((" + TGenericCTypes.CType(node.semanticType, ir) + ")0)"
				End If
				If node.children.length = 1 And TGenericCTypes.IsNullType(node.children[0].semanticType) And node.semanticType And node.semanticType.kind = TEMPLATE_TYPE_POINTER Then
					Return "((" + TGenericCTypes.CType(node.semanticType, ir) + ")0)"
				End If
				If node.children.length = 1 And TGenericCTypes.IsNullType(node.children[0].semanticType) And node.semanticType And node.semanticType.kind = TEMPLATE_TYPE_CALLABLE Then
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				If node.children.length = 1 And TGenericCTypes.IsNullType(node.children[0].semanticType) And TGenericCTypes.ManagedReferenceType(node.semanticType, ir) Then
					Return TGenericCTypes.NullValueForType(node.semanticType, ir)
				End If
				If node.children.length = 1 And TGenericCTypes.IsNullType(node.children[0].semanticType) And node.semanticType And node.semanticType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				If node.children.length = 1 And TGenericCTypes.IsNullType(node.children[0].semanticType) And node.semanticType And node.semanticType.runtimeKind = TEMPLATE_RUNTIME_ENUM Then
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
				If node.children.length = 1 And TGenericCTypes.ManagedReferenceType(node.children[0].semanticType, ir) And node.semanticType And node.semanticType.kind = TEMPLATE_TYPE_ARRAY Then
					Local targetEncoding:String = TGenericCTypes.ArrayElementEncoding(node.semanticType.elementType, ir)
					If Not targetEncoding.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3047", TBccMessages.GenericObjectArrayConversionTargetRuntimeElementEncoding())]
						Return "&bbEmptyArray"
					End If
					Return "bbArrayCastFromObject((BBOBJECT)" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ", ~q" + targetEncoding + "~q)"
				End If
				If node.children.length = 1 And TGenericCTypes.ManagedReferenceType(node.children[0].semanticType, ir) And TGenericCTypes.ManagedReferenceType(node.semanticType, ir) Then
					Local managedOperand:String = EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals)
					If node.valueText = CONVERSION_EXPLICIT Then
						If TGenericCTypes.EmbeddedTarget(ir) Then
							Local picoManagedClass:TGenericSpecializationNode = TypeSpecialization(node.semanticType, ir)
							If picoManagedClass Then Return "((struct " + picoManagedClass.readableAbiName + "_obj *)bmx_embedded_object_cast((void *)" + managedOperand + ", &" + picoManagedClass.readableAbiName + "_type))"
							Local picoManagedInterface:TGenericSpecializationNode = InterfaceSpecialization(node.semanticType, ir)
							If picoManagedInterface Then Return "((BMXEmbeddedObject *)bmx_embedded_interface_cast((void *)" + managedOperand + ", &" + picoManagedInterface.readableAbiName + "_ifc))"
						End If
						If TGenericCTypes.StringTemplateType(node.semanticType) Then Return "((BBSTRING)bbObjectStringcast((BBOBJECT)" + managedOperand + "))"
						Local managedClass:TGenericSpecializationNode = TypeSpecialization(node.semanticType, ir)
						If managedClass Then Return "((struct " + managedClass.readableAbiName + "_obj *)bbObjectDowncast((BBOBJECT)" + managedOperand + ", (BBClass *)&" + managedClass.readableAbiName + "))"
						Local managedInterface:TGenericSpecializationNode = InterfaceSpecialization(node.semanticType, ir)
						If managedInterface Then Return "((BBOBJECT)bbInterfaceDowncast((BBOBJECT)" + managedOperand + ", (BBINTERFACE)&" + managedInterface.readableAbiName + "_ifc))"
						If node.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS And node.semanticType.runtimeAbiName.length Then Return "((struct " + node.semanticType.runtimeAbiName + "_obj *)bbObjectDowncast((BBOBJECT)" + managedOperand + ", (BBClass *)&" + node.semanticType.runtimeAbiName + "))"
						If node.semanticType.runtimeKind = TEMPLATE_RUNTIME_INTERFACE And node.semanticType.runtimeAbiName.length Then Return "((BBOBJECT)bbInterfaceDowncast((BBOBJECT)" + managedOperand + ", (BBINTERFACE)&" + node.semanticType.runtimeAbiName + "_ifc))"
						If Not TGenericCTypes.IsObjectType(node.semanticType) And node.children[0].semanticType.CanonicalName() <> node.semanticType.CanonicalName() Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3047", TBccMessages.GenericManagedNarrowingConversionReachedGenericRawCCastFallback(node.children[0].semanticType.CanonicalName(), node.semanticType.CanonicalName()))]
							Return TGenericCTypes.DefaultValue(node.semanticType, ir)
						End If
					End If
					Return "((" + TGenericCTypes.CType(node.semanticType, ir) + ")" + managedOperand + ")"
				End If
				Local conversionSourceName:String = "<unknown>"
				Local conversionTargetName:String = "<unknown>"
				If node.children.length And node.children[0].semanticType Then conversionSourceName = node.children[0].semanticType.CanonicalName()
				If node.semanticType Then conversionTargetName = node.semanticType.CanonicalName()
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3047", TBccMessages.GenericConversionRequiresSupportedClosedAbiTypes(conversionSourceName, conversionTargetName))]
			Case TEMPLATE_NODE_NEW
			If TGenericSpecializationSupport.ScalarNumericType(node.semanticType) Then
				Local message:TLocalisedMessage = TLanguageMessages.BindingNewRejectsNumericType(node.semanticType.symbolName)
				If node.source Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMX3353", message, node.source.path, Null, node.source.line, node.source.column)]
				Else
					diagnostics :+ [TCompilerDiagnostic.Create("BMX3353", message)]
				End If
				Return TGenericCTypes.DefaultValue(node.semanticType, ir)
			End If
				If node.semanticType And node.semanticType.kind = TEMPLATE_TYPE_ARRAY Then
					If Not TCompilerGenericSpecializationLowerer.SupportedManagedArrayType(node.semanticType, ir) Or node.children.length <> node.semanticType.rank Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericManagedArrayAllocationRequiresIntegralLengthEachClosedRank())]
						Return "&bbEmptyArray"
					End If
					For Local dimensionNode:TGenericTemplateNode = EachIn node.children
						If Not TGenericCTypes.ScalarIntegralType(dimensionNode.semanticType) Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericManagedArrayAllocationDimensionsBeIntegral())]
							Return "&bbEmptyArray"
						End If
					Next
					If TGenericCTypes.EmbeddedTarget(ir) Then
						If node.semanticType.rank <> 1 Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericEmbeddedGenericManagedArrayAllocationRequiresDimension())]
							Return TGenericCTypes.DefaultValue(node.semanticType, ir)
						End If
						Return "bmx_embedded_array_new_1d((int32_t)(" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + "), (uint32_t)sizeof(" + TGenericCTypes.CType(node.semanticType.elementType, ir) + "), " + TGenericCTypes.EmbeddedGenericArrayElementKind(node.semanticType.elementType, ir) + ", " + EmbeddedGenericArrayInitializer(node.semanticType.elementType, ir) + ", " + TGenericCDebug.EmbeddedGenericValueDescriptor(node.semanticType.elementType, ir) + ")"
					End If
					If node.semanticType.rank = 1 And node.semanticType.elementType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
						Return "bbArrayNew1DStruct_" + TGenericCTypes.StructAbiName(node.semanticType.elementType, ir) + "(" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ")"
					End If
					Local elementEncoding:String = TGenericCTypes.ArrayElementEncoding(node.semanticType.elementType, ir)
					If Not elementEncoding.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3063", TBccMessages.GenericManagedArrayElementRuntimeEncoding())]
						Return "&bbEmptyArray"
					End If
					If node.semanticType.rank = 1 Then
						If node.semanticType.elementType.runtimeKind = TEMPLATE_RUNTIME_ENUM Then
							Return "bbArrayNew1DEnum(~q" + elementEncoding + "~q, " + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ", " + node.semanticType.elementType.runtimeAbiName + "_BBEnum_impl)"
						End If
						Return "bbArrayNew1D(~q" + elementEncoding + "~q, " + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals) + ")"
					End If
					If node.semanticType.elementType.runtimeKind = TEMPLATE_RUNTIME_STRUCT Then
						Local structDimensions:String
						For Local structDimension:TGenericTemplateNode = EachIn node.children
							structDimensions :+ ", " + EmitExpression(structDimension, ir, ownerMethod, diagnostics, locals)
						Next
						Return "bbArrayNewStruct(~q" + elementEncoding + "~q, sizeof(" + TGenericCTypes.CType(node.semanticType.elementType, ir) + "), bbStructElementInit_" + TGenericCTypes.StructAbiName(node.semanticType.elementType, ir) + ", " + node.semanticType.rank + structDimensions + ")"
					End If
					Local dimensions:String
					For Local dimension:TGenericTemplateNode = EachIn node.children
						dimensions :+ ", " + EmitExpression(dimension, ir, ownerMethod, diagnostics, locals)
					Next
					If node.semanticType.elementType.runtimeKind = TEMPLATE_RUNTIME_ENUM Then
						Return "bbArrayNewEnum(~q" + elementEncoding + "~q, " + node.semanticType.elementType.runtimeAbiName + "_BBEnum_impl, " + node.semanticType.rank + dimensions + ")"
					End If
					Return "bbArrayNew(~q" + elementEncoding + "~q, " + node.semanticType.rank + dimensions + ")"
				End If
				Local allocated:TGenericSpecializationNode = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(node.semanticType, ir)
				If allocated And allocated.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_CLASS Then
					Local allocationIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(allocated, diagnostics)
					If Not allocationIr Then Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					Local constructor:TCompilerGenericMethodIr = SelectConstructedConstructor(node, allocationIr)
					Local helperName:String = allocated.readableAbiName + "_New"
					If constructor Then
						helperName = constructor.abiName
					Else If node.children.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3039", TBccMessages.GenericConstructionRetainedConstructorMatchingClosedArgumentSignature(node.semanticType.CanonicalName()))]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local allocation:String = "((struct " + allocated.readableAbiName + "_obj *)" + helperName + "("
					If Not TGenericCTypes.EmbeddedTarget(ir) Then allocation :+ "(BBClass *)&" + allocated.readableAbiName
					For Local index:Int = 0 Until node.children.length
						If index Or Not TGenericCTypes.EmbeddedTarget(ir) Then allocation :+ ", "
					Local argument:TGenericTemplateNode = node.children[index]
					If argument.identity = "omitted-constructor-argument" Then argument = constructor.parameters[index].defaultValue
					allocation :+ EmitCallArgument(argument, constructor.parameters[index], ir, ownerMethod, diagnostics, locals)
					Next
					If constructor Then
						For Local index:Int = node.children.length Until constructor.parameters.length
							If index Or Not TGenericCTypes.EmbeddedTarget(ir) Then allocation :+ ", "
							allocation :+ EmitCallArgument(constructor.parameters[index].defaultValue, constructor.parameters[index], ir, ownerMethod, diagnostics, locals)
						Next
					End If
					Return allocation + "))"
				End If
				If allocated And allocated.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then
					Local allocationIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(allocated, diagnostics)
					If Not allocationIr Then Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					Local constructor:TCompilerGenericMethodIr = SelectConstructedConstructor(node, allocationIr)
					Local helperName:String = allocated.readableAbiName + "_New"
					If constructor Then
						helperName = constructor.abiName
					Else If node.children.length Or allocationIr.constructors.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3039", TBccMessages.GenericStructConstructionRetainedConstructorMatchingClosedArgumentSignature(node.semanticType.CanonicalName()))]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local construction:String = helperName + "("
					For Local index:Int = 0 Until node.children.length
						If index Then construction :+ ", "
					Local argument:TGenericTemplateNode = node.children[index]
					If argument.identity = "omitted-constructor-argument" Then argument = constructor.parameters[index].defaultValue
					construction :+ EmitCallArgument(argument, constructor.parameters[index], ir, ownerMethod, diagnostics, locals)
					Next
					If constructor Then
						For Local index:Int = node.children.length Until constructor.parameters.length
							If index Then construction :+ ", "
							construction :+ EmitCallArgument(constructor.parameters[index].defaultValue, constructor.parameters[index], ir, ownerMethod, diagnostics, locals)
						Next
					End If
					Return construction + ")"
				End If
				If allocated Then
					diagnostics :+ [TCompilerDiagnostic.Create("BMXC3039", TBccMessages.GenericConstructionInsideGenericBodyRequiresCanonicalGenericTypeStruct())]
					Return TGenericCTypes.DefaultValue(node.semanticType, ir)
				End If
			If node.semanticType And node.semanticType.runtimeKind = TEMPLATE_RUNTIME_STRUCT And node.semanticType.runtimeAbiName.length And Not node.children.length Then
				Return node.semanticType.runtimeAbiName + "_New_ObjectNew()"
			End If
				If node.semanticType And node.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS And Not node.children.length Then
					If TGenericCTypes.EmbeddedTarget(ir) Then Return "((struct " + node.semanticType.runtimeAbiName + "_obj *)_" + node.semanticType.runtimeAbiName + "_New_ObjectNew())"
					Return "((struct " + node.semanticType.runtimeAbiName + "_obj *)bbObjectNew((BBClass *)&" + node.semanticType.runtimeAbiName + "))"
				End If
			If node.semanticType And node.identity = "ordinary-constructor-signature" Then
					If Not node.referencedSymbol Or Not node.referencedSymbol.overloadKey.length Or TCompilerAbiNamer.Sanitize(node.referencedSymbol.overloadKey) <> node.referencedSymbol.overloadKey Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3062", TBccMessages.GenericParameterizedOrdinaryTypeConstructionStablePublishedAllocationAbi())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local signature:TGenericTemplateNode = node.children[0]
				Local structValue:Int = node.semanticType.runtimeKind = TEMPLATE_RUNTIME_STRUCT
				Local ordinaryAllocation:String = node.referencedSymbol.overloadKey + "("
				If Not structValue Then ordinaryAllocation = "((struct " + node.semanticType.runtimeAbiName + "_obj *)" + ordinaryAllocation
				Local hasClassArgument:Int = Not structValue And Not TGenericCTypes.EmbeddedTarget(ir)
				If hasClassArgument Then ordinaryAllocation :+ "(BBClass *)&" + node.semanticType.runtimeAbiName
					For Local index:Int = 1 Until node.children.length
						Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
						parameter.semanticType = signature.children[index - 1].semanticType
						parameter.passingMode = Int(signature.children[index - 1].valueText)
					If index > 1 Or hasClassArgument Then ordinaryAllocation :+ ", "
						ordinaryAllocation :+ EmitCallArgument(node.children[index], parameter, ir, ownerMethod, diagnostics, locals)
					Next
				If structValue Then Return ordinaryAllocation + ")"
				Return ordinaryAllocation + "))"
				End If
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3026", TBccMessages.GenericConstructionCanonicalReferencedSpecialization())]
			Case TEMPLATE_NODE_CALL
				If node.identity = "closure-call" Then
					If Not node.children.length Or Not node.children[0].semanticType Or node.children[0].semanticType.kind <> TEMPLATE_TYPE_CLOSURE Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3076", TBccMessages.GenericManagedClosureCallRetainedSignature())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local closureType:TTemplateTypeReference = node.children[0].semanticType
					If node.children.length - 1 <> closureType.arguments.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3076", TBccMessages.GenericManagedClosureCallArgumentCountNotMatchSignature())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local invocation:String = TGenericCClosures.ClosureCallHelperName(closureType) + "(" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals)
					For Local index:Int = 0 Until closureType.arguments.length
						Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
						parameter.semanticType = closureType.arguments[index]
						parameter.passingMode = closureType.callableParameterModes[index]
						invocation :+ ", " + EmitCallArgument(node.children[index + 1], parameter, ir, ownerMethod, diagnostics, locals)
					Next
					Return invocation + ")"
				End If
				If node.identity = "indirect-call" Then
					If Not node.children.length Or Not node.children[0].semanticType Or node.children[0].semanticType.kind <> TEMPLATE_TYPE_CALLABLE Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericIndirectCallRetainedCallableSignature())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local callableType:TTemplateTypeReference = node.children[0].semanticType
					If node.children.length - 1 <> callableType.arguments.length Then
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3075", TBccMessages.GenericIndirectCallArgumentCountNotMatchCallableSignature())]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local indirect:String = "((" + EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals)
					indirect :+ ")("
					For Local index:Int = 0 Until callableType.arguments.length
						If index Then indirect :+ ", "
						If callableType.callableParameterModes[index] = PARAMETER_PASS_VAR Then
							Local callableParameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
							callableParameter.semanticType = callableType.arguments[index]
							callableParameter.passingMode = PARAMETER_PASS_VAR
							indirect :+ EmitCallArgument(node.children[index + 1], callableParameter, ir, ownerMethod, diagnostics, locals)
						Else
							indirect :+ EmitExpression(node.children[index + 1], ir, ownerMethod, diagnostics, locals)
						End If
					Next
					Return indirect + "))"
				End If
				If node.children.length Then
					If node.identity.StartsWith("ordinary-interface-call") Then
						Local ordinaryInterfaceReceiver:String = EmitExpression(node.children[0], ir, ownerMethod, diagnostics, locals)
						Local ordinaryInterfaceCall:String = EmitOrdinaryInterfaceOperation(node, ordinaryInterfaceReceiver, ir, diagnostics, ownerMethod, locals)
						If ordinaryInterfaceCall.length Then Return ordinaryInterfaceCall
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					If node.children[0].kind = TEMPLATE_NODE_BLOCK And (node.children[0].valueText = "local-routine-signature" Or node.children[0].valueText = "local-routine-reference") Then
						Local inlineSignature:TGenericTemplateNode = node.children[0]
						Local parameterCount:Int = inlineSignature.children.length
						If inlineSignature.valueText = "local-routine-signature" Then parameterCount :- 1
						If parameterCount < 0 Or node.children.length <> parameterCount + 1 Then
							diagnostics :+ [TCompilerDiagnostic.Create("BMXC3068", TBccMessages.GenericInlineLocalRoutineInvalidCanonicalSignature(node.valueText))]
							Return TGenericCTypes.DefaultValue(node.semanticType, ir)
						End If
						Local helperCall:String = TGenericCClosures.LocalRoutineAbiName(ownerMethod, inlineSignature, node.valueText) + "("
						Local emittedArgumentCount:Int
						For Local signatureIndex:Int = 0 Until parameterCount
							If inlineSignature.children[signatureIndex].valueText <> "capture:self" Then Continue
							helperCall :+ "self"
							emittedArgumentCount :+ 1
						Next
						For Local signatureIndex:Int = 0 Until parameterCount
							If inlineSignature.children[signatureIndex].valueText = "capture:self" Then Continue
							If emittedArgumentCount Then helperCall :+ ", "
							Local localParameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
							localParameter.semanticType = inlineSignature.children[signatureIndex].semanticType
							If inlineSignature.children[signatureIndex].valueText.StartsWith("capture:outer:") Then localParameter.passingMode = PARAMETER_PASS_VAR Else localParameter.passingMode = Int(inlineSignature.children[signatureIndex].identity)
							If Not localParameter.passingMode Then localParameter.passingMode = PARAMETER_PASS_VALUE
							If inlineSignature.children[signatureIndex].valueText.StartsWith("capture:outer:") Then
								Local captureExpression:String = EmitExpression(node.children[signatureIndex + 1], ir, ownerMethod, diagnostics, locals)
								Local outerParameter:TGenericTemplateValueParameter
								For Local candidate:TGenericTemplateValueParameter = EachIn ownerMethod.parameters
									If candidate.name.ToLower() = inlineSignature.children[signatureIndex].valueText[14..].ToLower() Then outerParameter = candidate; Exit
								Next
								If outerParameter And outerParameter.passingMode = PARAMETER_PASS_VAR Then
									helperCall :+ TCompilerAbiNamer.Sanitize(outerParameter.name)
								Else
									helperCall :+ "(&(" + captureExpression + "))"
								End If
							Else
								helperCall :+ EmitCallArgument(node.children[signatureIndex + 1], localParameter, ir, ownerMethod, diagnostics, locals)
							End If
							emittedArgumentCount :+ 1
						Next
						Return helperCall + ")"
					End If
					If node.children[0].kind = TEMPLATE_NODE_BLOCK And node.children[0].valueText = "ordinary-routine-signature" Then
						If TGenericCTypes.EmbeddedTarget(ir) And (node.valueText.ToLower() = "min" Or node.valueText.ToLower() = "max") And node.children.length = 3 Then
							Local comparison:String = "<"
							If node.valueText.ToLower() = "max" Then comparison = ">"
							Local valueType:String = TGenericCTypes.CType(node.semanticType, ir)
							Return "({ " + valueType + " bmx_minmax_left = " + EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals) + "; " + valueType + " bmx_minmax_right = " + EmitExpression(node.children[2], ir, ownerMethod, diagnostics, locals) + "; bmx_minmax_left " + comparison + " bmx_minmax_right ? bmx_minmax_left : bmx_minmax_right; })"
						End If
						If node.referencedSymbol And node.referencedSymbol.overloadKey.length Then
							If TGenericCTypes.EmbeddedTarget(ir) And ir.isStruct And TGenericCDeclarations.EmbeddedStructCallRequiresSequence(node) Then Return EmitEmbeddedSequencedOrdinaryCall(node, ir, ownerMethod, diagnostics, locals)
							Local ordinaryName:String = node.referencedSymbol.overloadKey
							' Sqr maps directly to C math for source-owned generic units,
							' which may not include BRL.Math's generated module header.
							If ordinaryName = "bbSqr" Then ordinaryName = "sqrt"
							If ordinaryName = "bbSqrf" Then ordinaryName = "sqrtf"
							Local ordinaryCall:String = ordinaryName + "("
							Local ordinarySignature:TGenericTemplateNode = node.children[0]
							Local ordinaryNativeParameterTypes:String[] = TCompilerNativeDeclaration.ParameterTypes(ordinarySignature.identity)
							For Local index:Int = 1 Until node.children.length
								If index > 1 Then ordinaryCall :+ ", "
								Local ordinaryArgument:String = EmitExpression(node.children[index], ir, ownerMethod, diagnostics, locals)
								If index - 1 < ordinarySignature.children.length Then
									Local ordinaryParameter:TGenericTemplateNode = ordinarySignature.children[index - 1]
									Local ordinaryParameterType:String = TGenericCTypes.CType(ordinaryParameter.semanticType, ir)
									If ordinaryParameter.valueText = "ordinary-struct-receiver" Then
										If node.identity = "struct-null-overload" Then
											ordinaryArgument = StructNullOperatorReceiver(node.children[index], ordinaryArgument, ir)
										Else
											ordinaryArgument = "(&(" + ordinaryArgument + "))"
										End If
									Else If Int(ordinaryParameter.valueText) = PARAMETER_PASS_VAR Then
										Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
										parameter.semanticType = ordinaryParameter.semanticType
										parameter.passingMode = PARAMETER_PASS_VAR
										ordinaryArgument = EmitCallArgument(node.children[index], parameter, ir, ownerMethod, diagnostics, locals)
									Else If ordinaryParameterType.length And Not TGenericCTypes.EmbeddedGenericStructValueType(ordinaryParameter.semanticType, ir) Then
										ordinaryArgument = "((" + ordinaryParameterType + ")" + ordinaryArgument + ")"
									End If
								End If
								If index - 1 < ordinaryNativeParameterTypes.length Then ordinaryArgument = "((" + ordinaryNativeParameterTypes[index - 1] + ")" + ordinaryArgument + ")"
								ordinaryCall :+ ordinaryArgument
							Next
							ordinaryCall :+ ")"
							If ordinarySignature.identity.length And TGenericCTypes.CType(node.semanticType, ir) <> "void" Then ordinaryCall = "((" + TGenericCTypes.CType(node.semanticType, ir) + ")(" + ordinaryCall + "))"
							Return ordinaryCall
						End If
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericOrdinaryRoutineDependencyStableLinkageIdentity(node.valueText))]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					If node.children[0].kind = TEMPLATE_NODE_BLOCK And node.children[0].valueText = "runtime-header-routine" Then
						If node.referencedSymbol And node.referencedSymbol.overloadKey.length Then
							Local runtimeRoutineName:String = node.referencedSymbol.overloadKey
							Local runtimeSignature:TGenericTemplateNode = node.children[0]
							Local embeddedStaticStringRuntime:Int = TGenericCTypes.EmbeddedTarget(ir) And runtimeRoutineName.StartsWith("bbString")
							Local embeddedBuiltinRuntime:Int = embeddedStaticStringRuntime
							Local runtimeReceiverType:TTemplateTypeReference
							If node.children.length > 1 Then runtimeReceiverType = node.children[1].semanticType
							If TGenericCTypes.EmbeddedTarget(ir) And runtimeReceiverType And (TGenericCTypes.StringTemplateType(runtimeReceiverType) Or runtimeReceiverType.kind = TEMPLATE_TYPE_ARRAY) Then embeddedBuiltinRuntime = True
							If embeddedBuiltinRuntime Then
								If embeddedStaticStringRuntime Then runtimeRoutineName = TGenericCTypes.EmbeddedStringRuntimeFunctionName(runtimeRoutineName) Else runtimeRoutineName = TGenericCTypes.EmbeddedBuiltinRuntimeFunctionName(runtimeRoutineName, runtimeReceiverType)
								If Not runtimeRoutineName.length Then
									diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericBuiltinRuntimeOperationEmbeddedImplementation(node.valueText))]
									Return TGenericCTypes.DefaultValue(node.semanticType, ir)
								End If
							End If
							Local runtimeCall:String = runtimeRoutineName + "("
							Local runtimeNativeParameterTypes:String[] = TCompilerNativeDeclaration.ParameterTypes(runtimeSignature.identity)
							For Local index:Int = 1 Until node.children.length
								If index > 1 Then runtimeCall :+ ", "
								Local runtimeArgument:String
								If index - 1 < runtimeSignature.children.length And Int(runtimeSignature.children[index - 1].valueText) = PARAMETER_PASS_VAR Then
									Local parameter:TGenericTemplateValueParameter = New TGenericTemplateValueParameter
									parameter.semanticType = runtimeSignature.children[index - 1].semanticType
									parameter.passingMode = PARAMETER_PASS_VAR
									runtimeArgument = EmitCallArgument(node.children[index], parameter, ir, ownerMethod, diagnostics, locals)
								Else
									runtimeArgument = EmitExpression(node.children[index], ir, ownerMethod, diagnostics, locals)
								End If
								If index - 1 < runtimeNativeParameterTypes.length Then runtimeArgument = "((" + runtimeNativeParameterTypes[index - 1] + ")" + runtimeArgument + ")"
								runtimeCall :+ runtimeArgument
							Next
							runtimeCall :+ ")"
							If runtimeSignature.identity.length And TGenericCTypes.CType(node.semanticType, ir) <> "void" Then runtimeCall = "((" + TGenericCTypes.CType(node.semanticType, ir) + ")(" + runtimeCall + "))"
							Return runtimeCall
						End If
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3048", TBccMessages.GenericRuntimeHeaderRoutineDependencyStableLinkageIdentity(node.valueText))]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					If node.children[0].kind = TEMPLATE_NODE_BLOCK And node.children[0].valueText = "routine-type-arguments" Then
						Local routineTarget:TGenericSpecializationNode = TGenericCTypes.ReferencedRoutineCall(node, ir)
						If routineTarget Then
							Local routineTargetIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(routineTarget, diagnostics)
							If Not routineTargetIr Or Not routineTargetIr.routine Then Return TGenericCTypes.DefaultValue(node.semanticType, ir)
							Local routineCall:String = routineTarget.readableAbiName + "("
							Local argumentStart:Int = 1
							If routineTarget.artifact.isMethod And node.children.length > 1 Then
								Local targetReceiver:TTemplateTypeReference = TTemplateTypeSubstitution.Apply(routineTarget.artifact.containingType, routineTarget.key.containingTypeArguments, routineTarget.key.typeArguments)
								Local targetReceiverCType:String = TGenericCTypes.CType(targetReceiver, ir)
								Local receiverExpression:String = EmitExpression(node.children[1], ir, ownerMethod, diagnostics, locals)
								If targetReceiverCType.length Then receiverExpression = "((" + targetReceiverCType + ")" + receiverExpression + ")"
								routineCall :+ receiverExpression
								argumentStart = 2
							End If
							For Local index:Int = argumentStart Until node.children.length
								If index > argumentStart Or argumentStart > 1 Then routineCall :+ ", "
								routineCall :+ EmitCallArgument(node.children[index], routineTargetIr.routine.parameters[index - argumentStart], ir, ownerMethod, diagnostics, locals)
							Next
							Return routineCall + ")"
						End If
						diagnostics :+ [TCompilerDiagnostic.Create("BMXC3027", TBccMessages.GenericRoutineCallCanonicalReferencedSpecialization(node.valueText))]
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local receiverNode:TGenericTemplateNode = node.children[0]
					If node.identity.StartsWith("ordinary-object-slot") Then Return EmitOrdinaryObjectSlotOperation(node, EmitExpression(receiverNode, ir, ownerMethod, diagnostics, locals), ir, diagnostics, ownerMethod, locals)
					If node.runtimeDispatchKind = TEMPLATE_DISPATCH_ORDINARY_CLASS And receiverNode.semanticType And receiverNode.semanticType.runtimeKind = TEMPLATE_RUNTIME_CLASS Then
						Return EmitOrdinaryClassOperation(node, EmitExpression(receiverNode, ir, ownerMethod, diagnostics, locals), ir, diagnostics, ownerMethod, locals)
					End If
					If receiverNode.kind = TEMPLATE_NODE_SELF And receiverNode.valueText = "self" Then
						Local selfExpression:String = TGenericCClosures.ClosureSelfExpression(ownerMethod)
						If ir.isInterface Then
							Local interfaceMethod:TCompilerGenericMethodIr = InterfaceOperation(ir.specialization, node, ir, diagnostics)
							If interfaceMethod Then Return EmitInterfaceCall(ir.specialization, node, interfaceMethod, selfExpression, ir, ownerMethod, diagnostics, locals)
							Return TGenericCTypes.DefaultValue(node.semanticType, ir)
						End If
						Local selfMethod:TCompilerGenericMethodIr = VirtualSelfMethod(node, ir, diagnostics)
						If selfMethod Then
							If ir.isStruct Then
								Local directStructCall:String = selfMethod.abiName + "(" + selfExpression
								For Local index:Int = 1 Until node.children.length
									directStructCall :+ ", " + EmitCallArgument(node.children[index], selfMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
								Next
								Return directStructCall + ")"
							End If
							If TGenericCTypes.EmbeddedTarget(ir) Or selfMethod.ordinaryOwner.length Or IsGenericObjectHook(selfMethod) Then
								Return EmitTypeOperation(ir.specialization, node, selfMethod, selfExpression, ir, ownerMethod, diagnostics, locals)
							End If
							Local selfOwner:TGenericSpecializationNode = selfMethod.declaringSpecialization
							If Not selfOwner Then selfOwner = ir.specialization
							Local selfCall:String = selfExpression + "->clas->" + selfMethod.slotName + "("
							If Not selfMethod.isTypeFunction Then selfCall :+ "(struct " + selfOwner.readableAbiName + "_obj *)" + selfExpression
							For Local index:Int = 1 Until node.children.length
								If index > 1 Or Not selfMethod.isTypeFunction Then selfCall :+ ", "
								selfCall :+ EmitCallArgument(node.children[index], selfMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
							Next
							Return selfCall + ")"
						End If
						Return TGenericCTypes.DefaultValue(node.semanticType, ir)
					End If
					Local target:TGenericSpecializationNode
					If receiverNode Then target = TCompilerGenericSpecializationLowerer.ReferencedSpecialization(receiverNode.semanticType, ir)
					If target Then
						If target.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Then
							Local interfaceMethod:TCompilerGenericMethodIr = InterfaceOperation(target, node, ir, diagnostics)
							If interfaceMethod And receiverNode.kind = TEMPLATE_NODE_SELF And receiverNode.valueText = "super" Then
								Local directCall:String = interfaceMethod.abiName + "((BBOBJECT)" + EmitExpression(receiverNode, ir, ownerMethod, diagnostics, locals)
								For Local index:Int = 1 Until node.children.length
									directCall :+ ", " + EmitCallArgument(node.children[index], interfaceMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
								Next
								Return directCall + ")"
							End If
							If interfaceMethod Then Return EmitInterfaceCall(target, node, interfaceMethod, EmitExpression(receiverNode, ir, ownerMethod, diagnostics, locals), ir, ownerMethod, diagnostics, locals)
							Return TGenericCTypes.DefaultValue(node.semanticType, ir)
						End If
						Local targetMethod:TCompilerGenericMethodIr = TGenericCDeclarations.TypeOperation(target, node, ir, diagnostics)
						If Not targetMethod Then Return TGenericCTypes.DefaultValue(node.semanticType, ir)
						Local receiverExpression:String = EmitExpression(receiverNode, ir, ownerMethod, diagnostics, locals)
						Local methodOwner:TGenericSpecializationNode = targetMethod.declaringSpecialization
						If Not methodOwner Then methodOwner = target
						If target.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_STRUCT Then
							Return EmitStructOperation(target, node, targetMethod, receiverExpression, ir, ownerMethod, diagnostics, locals)
						End If
						If receiverNode.kind <> TEMPLATE_NODE_SELF Or receiverNode.valueText <> "super" Then
							Return EmitTypeOperation(target, node, targetMethod, receiverExpression, ir, ownerMethod, diagnostics, locals)
						End If
						Local result:String = targetMethod.abiName + "((struct " + methodOwner.readableAbiName + "_obj *)" + receiverExpression
						For Local index:Int = 1 Until node.children.length
							result :+ ", " + EmitCallArgument(node.children[index], targetMethod.parameters[index - 1], ir, ownerMethod, diagnostics, locals)
						Next
						Return result + ")"
					End If
				End If
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3027", TBccMessages.GenericReceiverCallCanonicalReferencedSpecialization(node.valueText))]
		End Select
		Return TGenericCTypes.DefaultValue(node.semanticType, ir)
	End Function

	Function FieldMatchesNode:Int(irField:TCompilerGenericFieldIr, node:TGenericTemplateNode)
		If Not irField Or Not node Or irField.name.ToLower() <> node.valueText.ToLower() Then Return False
		If irField.ordinaryOwner.length And node.referencedSymbol And node.referencedSymbol.qualifiedName.length Then
			Return node.referencedSymbol.qualifiedName.ToLower() = (irField.ordinaryOwner + "." + irField.name).ToLower()
		End If
		If Not node.referencedSymbol Or Not node.referencedSymbol.qualifiedName.length Or Not irField.declaringSpecialization Or Not irField.declaringSpecialization.artifact Or Not irField.declaringSpecialization.artifact.identity Then Return True
		Local expectedQualifiedName:String = irField.declaringSpecialization.artifact.identity.qualifiedName + "." + irField.name
		If node.referencedSymbol.qualifiedName.ToLower() <> expectedQualifiedName.ToLower() Then Return False
		Local expectedModule:String = irField.declaringSpecialization.artifact.identity.moduleName
		Return Not expectedModule.length Or Not node.referencedSymbol.moduleName.length Or expectedModule.ToLower() = node.referencedSymbol.moduleName.ToLower()
	End Function

	Function StaticFieldForNode:TCompilerGenericFieldIr(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not node Or Not ir Then Return Null
		Local ownerName:String
		If node.referencedSymbol Then
			ownerName = node.referencedSymbol.qualifiedName
			Local dot:Int = ownerName.FindLast(".")
			If dot >= 0 Then ownerName = ownerName[..dot] Else ownerName = ""
		End If
		If Not ownerName.length Or (ir.specialization.artifact.identity And ir.specialization.artifact.identity.qualifiedName.ToLower() = ownerName.ToLower()) Then
			For Local staticField:TCompilerGenericFieldIr = EachIn ir.staticFields
				If staticField.name.ToLower() = node.valueText.ToLower() Then Return staticField
			Next
		End If
		For Local referenced:TGenericSpecializationNode = EachIn ir.referencedSpecializations
			If referenced.IsAbiReferenceOnly() Then Continue
			If ownerName.length And referenced.artifact.identity.qualifiedName.ToLower() <> ownerName.ToLower() Then Continue
			Local referencedIr:TCompilerGenericSpecializationIr = TCompilerGenericSpecializationLowerer.Lower(referenced, diagnostics)
			If Not referencedIr Then Continue
			For Local staticField:TCompilerGenericFieldIr = EachIn referencedIr.staticFields
				If staticField.name.ToLower() = node.valueText.ToLower() Then Return staticField
			Next
		Next
		Return Null
	End Function

	Function SelectConstructedConstructor:TCompilerGenericMethodIr(node:TGenericTemplateNode, allocationIr:TCompilerGenericSpecializationIr)
		If Not node Or Not allocationIr Then Return Null
		If node.referencedSymbol And node.referencedSymbol.overloadKey.StartsWith("resolved-constructor:") Then
			Local signatureKey:String = node.referencedSymbol.overloadKey["resolved-constructor:".length..]
			For Local constructor:TCompilerGenericMethodIr = EachIn allocationIr.constructors
				If constructor.signatureKey = signatureKey Then Return constructor
			Next
			Return Null
		End If
		For Local constructor:TCompilerGenericMethodIr = EachIn allocationIr.constructors
			If node.referencedSymbol And node.referencedSymbol.overloadKey <> "new/" + constructor.parameters.length Then Continue
			If ConstructedConstructorMatches(node, constructor) Then Return constructor
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn allocationIr.constructors
			If ConstructedConstructorMatches(node, constructor) Then Return constructor
		Next
		Return Null
	End Function

	Function ConstructedConstructorMatches:Int(node:TGenericTemplateNode, constructor:TCompilerGenericMethodIr)
		If Not node Or Not constructor Or node.children.length > constructor.parameters.length Then Return False
		For Local index:Int = 0 Until node.children.length
			If node.children[index] And node.children[index].identity = "omitted-constructor-argument" Then
				If Not constructor.parameters[index].optional Or Not constructor.parameters[index].defaultValue Then Return False
				Continue
			End If
			If Not constructor.parameters[index].semanticType Or Not node.children[index] Or Not node.children[index].semanticType Or constructor.parameters[index].semanticType.CanonicalName() <> node.children[index].semanticType.CanonicalName() Then Return False
		Next
		For Local index:Int = node.children.length Until constructor.parameters.length
			If Not constructor.parameters[index].optional Or Not constructor.parameters[index].defaultValue Then Return False
		Next
		Return True
	End Function

	Function VirtualSelfMethod:TCompilerGenericMethodIr(call:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, diagnostics:TCompilerDiagnostic[] Var)
		If Not call Or Not call.referencedSymbol Or Not ir Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3061", TBccMessages.GenericSelfCallCanonicalSymbolicMethodIdentity())]
			Return Null
		End If
		Local result:TCompilerGenericMethodIr
		For Local candidate:TCompilerGenericMethodIr = EachIn ir.methods
			If candidate.name.ToLower() <> call.valueText.ToLower() Then Continue
			If candidate.parameters.length <> call.children.length - 1 Then Continue
			If Not call.semanticType Or candidate.returnType.CanonicalName() <> call.semanticType.CanonicalName() Then Continue
			Local matches:Int = True
			For Local index:Int = 0 Until candidate.parameters.length
				If Not call.children[index + 1] Or Not call.children[index + 1].semanticType Or candidate.parameters[index].semanticType.CanonicalName() <> call.children[index + 1].semanticType.CanonicalName() Then
					matches = False
					Exit
				End If
			Next
			If Not matches Then Continue
			If result Then
				diagnostics :+ [TCompilerDiagnostic.Create("BMXC3061", TBccMessages.GenericSelfCallAmbiguousSpecialization(call.valueText))]
				Return Null
			End If
			result = candidate
		Next
		If Not result Then diagnostics :+ [TCompilerDiagnostic.Create("BMXC3061", TBccMessages.GenericSelfCallExactCanonicalVirtualSlot(call.valueText))]
		Return result
	End Function

	Function EmitEmbeddedSequencedOrdinaryCall:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap)
		Local signature:TGenericTemplateNode = node.children[0]
		Local result:String = "({ "
		Local rootSlots:String[]
		For Local index:Int = 1 Until node.children.length
			Local parameterType:TTemplateTypeReference = signature.children[index - 1].semanticType
			Local argumentName:String = "bmx_seq_arg" + (index - 1)
			result :+ TGenericCTypes.CValueDeclaration(parameterType, argumentName, ir) + " = " + TGenericCTypes.DefaultValue(parameterType, ir) + "; "
			Local slot:String = TGenericCDebug.EmbeddedGenericRootSlot(parameterType, "&" + argumentName, ir)
			If slot.length Then rootSlots :+ [slot]
		Next
		If rootSlots.length Then
			result :+ "BMXEmbeddedRootFrame bmx_seq_frame; BMXEmbeddedRootSlot bmx_seq_slots[" + rootSlots.length + "] = { "
			For Local index:Int = 0 Until rootSlots.length
				If index Then result :+ ", "
				result :+ rootSlots[index]
			Next
			result :+ " }; bmx_embedded_root_frame_enter(&bmx_seq_frame, bmx_seq_slots, " + rootSlots.length + "); "
		End If
		Local invocation:String = node.referencedSymbol.overloadKey + "("
		For Local index:Int = 1 Until node.children.length
			Local argumentName:String = "bmx_seq_arg" + (index - 1)
			Local parameterType:TTemplateTypeReference = signature.children[index - 1].semanticType
			result :+ argumentName + " = (" + TGenericCTypes.CType(parameterType, ir) + ")( " + EmitExpression(node.children[index], ir, ownerMethod, diagnostics, locals) + " ); "
			If index > 1 Then invocation :+ ", "
			invocation :+ argumentName
		Next
		invocation :+ ")"
		If TGenericCTypes.VoidType(node.semanticType) Then
			result :+ invocation + "; "
		Else
			result :+ TGenericCTypes.CValueDeclaration(node.semanticType, "bmx_seq_result", ir) + " = " + invocation + "; "
		End If
		If rootSlots.length Then result :+ "bmx_embedded_root_frame_leave(&bmx_seq_frame); "
		If Not TGenericCTypes.VoidType(node.semanticType) Then result :+ "bmx_seq_result; "
		Return result + "})"
	End Function

	Function EmitCallArgument:String(argument:TGenericTemplateNode, parameter:TGenericTemplateValueParameter, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap)
		If Not parameter Or parameter.passingMode = PARAMETER_PASS_VALUE Then Return EmitExpression(argument, ir, ownerMethod, diagnostics, locals)
		If parameter.passingMode <> PARAMETER_PASS_VAR Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3070", TBccMessages.GenericCallParameterUnknownPassingMode())]
			Return "0"
		End If
		If argument And argument.kind = TEMPLATE_NODE_CONVERSION And argument.valueText = CONVERSION_POINTER_TO_VAR_REFERENCE And argument.children.length = 1 Then
			Return EmitExpression(argument.children[0], ir, ownerMethod, diagnostics, locals)
		End If
		If argument And argument.kind = TEMPLATE_NODE_CONVERSION And argument.valueText = CONVERSION_VAR_REFERENCE And argument.children.length = 1 Then
			Local operandExpression:String = EmitExpression(argument.children[0], ir, ownerMethod, diagnostics, locals)
			If ownerMethod Then
				For Local ownerParameter:TGenericTemplateValueParameter = EachIn ownerMethod.parameters
					Local parameterName:String = TCompilerAbiNamer.Sanitize(ownerParameter.name)
					If ownerParameter.passingMode = PARAMETER_PASS_VAR And operandExpression = "(*" + parameterName + ")" Then Return parameterName
				Next
			End If
			Return "(&(" + operandExpression + "))"
		End If
		If Not argument Or (argument.kind <> TEMPLATE_NODE_NAME And argument.kind <> TEMPLATE_NODE_MEMBER And argument.kind <> TEMPLATE_NODE_ARRAY_ELEMENT) Then
			diagnostics :+ [TCompilerDiagnostic.Create("BMXC3070", TBccMessages.GenericVarArgumentRequiresRetainedAddressableReferenceConversion())]
			Return "0"
		End If
		Return "(&(" + EmitExpression(argument, ir, ownerMethod, diagnostics, locals) + "))"
	End Function

	Function EmitEmbeddedSequencedStringConcat:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap)
		Local result:String = "({ const BMXEmbeddedString *bmx_concat_left = &bmx_embedded_empty_string; "
		result :+ "const BMXEmbeddedString *bmx_concat_right = &bmx_embedded_empty_string; "
		result :+ "BMXEmbeddedRootFrame bmx_concat_frame; BMXEmbeddedRootSlot bmx_concat_slots[2] = { "
		result :+ "{ (void *)&bmx_concat_left, BMX_EMBEDDED_ROOT_STRING, 0 }, "
		result :+ "{ (void *)&bmx_concat_right, BMX_EMBEDDED_ROOT_STRING, 0 } }; "
		result :+ "bmx_embedded_root_frame_enter(&bmx_concat_frame, bmx_concat_slots, 2); "
		result :+ "bmx_concat_left = " + EmitStringConcatOperand(node.children[0], ir, ownerMethod, diagnostics, locals) + "; "
		result :+ "bmx_concat_right = " + EmitStringConcatOperand(node.children[1], ir, ownerMethod, diagnostics, locals) + "; "
		result :+ "const BMXEmbeddedString *bmx_concat_result = bmx_embedded_string_concat(bmx_concat_left, bmx_concat_right); "
		result :+ "bmx_embedded_root_frame_leave(&bmx_concat_frame); bmx_concat_result; })"
		Return result
	End Function

	Function EmitStringConcatOperand:String(node:TGenericTemplateNode, ir:TCompilerGenericSpecializationIr, ownerMethod:TCompilerGenericMethodIr, diagnostics:TCompilerDiagnostic[] Var, locals:TMap)
		Local expression:String = EmitExpression(node, ir, ownerMethod, diagnostics, locals)
		If TGenericCTypes.StringTemplateType(node.semanticType) Then Return expression
		Return TGenericCTypes.NumericToString(expression, node.semanticType, diagnostics, ir)
	End Function
End Type
