' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import BRL.Map
Import BRL.StringBuilder
Import Collections.StringMap
Import Crypto.SHA256Digest
Import BlitzMax.Language
Import BlitzMax.Locale
Import "abi_naming.bmx"
Import "bcc_messages.generated.bmx"
Import "compiler_diagnostic.bmx"
Import "compiler_target_profile.bmx"
Import "struct_comparison.bmx"

Const GENERIC_SPECIALIZATION_MANIFEST_VERSION:Int = 1
Const GENERIC_SPECIALIZATION_UNIT_POLICY_VERSION:Int = 125
Const GENERIC_SPECIALIZATION_OUTPUT_DIRECTORY:String = ".generics"

Const GENERIC_REQUEST_TYPE_USE:Int = 1
Const GENERIC_REQUEST_ALLOCATION:Int = 2
Const GENERIC_REQUEST_MEMBER_CALL:Int = 3
Const GENERIC_REQUEST_SIGNATURE:Int = 4
Const GENERIC_REQUEST_TRANSITIVE:Int = 5
Const GENERIC_REQUEST_INHERITANCE:Int = 6
Const GENERIC_REQUEST_INTERFACE:Int = 7
Const GENERIC_REQUEST_ROUTINE_CALL:Int = 8
Const GENERIC_REQUEST_LAYOUT:Int = 9
Const GENERIC_REQUEST_INTERFACE_METHOD_IMPLEMENTATION:Int = 10
Const GENERIC_REQUEST_ABSTRACT_METHOD_IMPLEMENTATION:Int = 11
Const GENERIC_REQUEST_ABI_REFERENCE:Int = 12
Const GENERIC_REQUEST_INITIALIZATION:Int = 13

' A malformed executable specialization graph must fail deterministically
' instead of creating an unbounded family of ever-more-nested instances.
Const GENERIC_SPECIALIZATION_MAX_EXPANSION_DEPTH:Int = 64

Const GENERIC_SPECIALIZATION_DECLARED:Int = 1
Const GENERIC_SPECIALIZATION_EXPANDING:Int = 2
Const GENERIC_SPECIALIZATION_BOUND:Int = 3
Const GENERIC_SPECIALIZATION_LOWERING:Int = 4
Const GENERIC_SPECIALIZATION_COMPLETE:Int = 5
Const GENERIC_SPECIALIZATION_FAILED:Int = 6

Type TCompilerGenericConfiguration
	Field languageLinkageRevision:String
	Field compilerIrRevision:String
	Field runtimeAbiRevision:String
	Field compilerBackendRevision:String
	Field targetPlatform:String
	Field targetArchitecture:String
	Field pointerWidth:Int
	Field buildMode:String
	Field applicationIdentity:String
	Field applicationCacheTag:String
	Field applicationType:String
	Field frameworkModule:String
	Field debugInstrumentation:Int
	Field gdbDebug:Int
	Field coverageInstrumentation:Int
	Field threadingMode:String
	Field exceptionMode:String
	Field garbageCollectorMode:String
	Field cpuMode:String
	Field fpuMode:String
	Field simdMode:String
	Field conditionalEnvironmentRevision:String
	' The planner fully populates configurations before registry construction.
	Field cachedSemanticIdentityConfiguration:String
	Field cachedCodeGenerationConfiguration:String

	Method SemanticIdentityConfiguration:String()
		If Not cachedSemanticIdentityConfiguration.length Then cachedSemanticIdentityConfiguration = "language=" + languageLinkageRevision.ToLower()
		Return cachedSemanticIdentityConfiguration
	End Method

	Method CodeGenerationConfiguration:String()
		If cachedCodeGenerationConfiguration.length Then Return cachedCodeGenerationConfiguration
		Local result:String = SemanticIdentityConfiguration()
		result :+ "|ir=" + compilerIrRevision.ToLower()
		result :+ "|runtime=" + runtimeAbiRevision.ToLower()
		result :+ "|backend=" + compilerBackendRevision.ToLower()
		result :+ "|target=" + targetPlatform.ToLower()
		result :+ "|arch=" + targetArchitecture.ToLower()
		result :+ "|ptr=" + pointerWidth
		result :+ "|mode=" + buildMode.ToLower()
		result :+ "|application-identity=" + applicationIdentity.ToLower()
		If applicationCacheTag.length Then result :+ "|application-cache-tag=" + applicationCacheTag
		result :+ "|application=" + applicationType.ToLower()
		result :+ "|framework=" + frameworkModule.ToLower()
		result :+ "|debug=" + debugInstrumentation
		result :+ "|gdb=" + gdbDebug
		result :+ "|coverage=" + coverageInstrumentation
		result :+ "|threads=" + threadingMode.ToLower()
		result :+ "|exceptions=" + exceptionMode.ToLower()
		result :+ "|gc=" + garbageCollectorMode.ToLower()
		result :+ "|cpu=" + cpuMode.ToLower()
		result :+ "|fpu=" + fpuMode.ToLower()
		result :+ "|simd=" + simdMode.ToLower()
		result :+ "|conditions=" + conditionalEnvironmentRevision.ToLower()
		result :+ "|unit-policy=" + GENERIC_SPECIALIZATION_UNIT_POLICY_VERSION
		cachedCodeGenerationConfiguration = result
		Return cachedCodeGenerationConfiguration
	End Method
End Type

Type TCompilerDirectMethodAbi
	Function HasGenericMethod:Int(symbol:TSymbol)
		If Not symbol Or (symbol.kind <> SYMBOL_TYPE And symbol.kind <> SYMBOL_STRUCT) Or symbol.genericArity Or Not symbol.memberScope Then Return False
		For Local member:TSymbol = EachIn symbol.memberScope.declaredSymbols
			If member.kind <> SYMBOL_ROUTINE Or member.genericArity <= 0 Then Continue
			Local declaration:TRoutineDeclarationSyntax = TRoutineDeclarationSyntax(member.declaration)
			If declaration And declaration.isMethod Then Return True
		Next
		Return False
	End Function

	Function OwnerAbiName:String(model:TSemanticModel, symbol:TSymbol)
		If Not symbol Then Return ""
		If symbol.isImported Then Return symbol.externalName
		If model And model.moduleName.length And symbol.visibility = VISIBILITY_PUBLIC Then Return TCompilerAbiNamer.ClassName(model, symbol, "")
		Local compilationIdentity:String = symbol.originModule
		If Not compilationIdentity.length And model Then compilationIdentity = model.moduleName
		If Not compilationIdentity.length Then compilationIdentity = "source:" + symbol.originPath
		Local semanticIdentity:String = compilationIdentity.ToLower() + "::" + symbol.QualifiedName().ToLower()
		Local digest:String = TCompilerStableDigest.Sha256(semanticIdentity)
		Return "bmx_direct_" + TCompilerAbiNamer.Sanitize(symbol.QualifiedName().ToLower()) + "_" + digest[..16]
	End Function

End Type

Type TCompilerGenericInheritance
	Function ConstructedOwnerType:TNamedSemanticType(receiver:TSemanticType, owner:TSymbol, model:TSemanticModel, depth:Int = 0)
		If depth > 64 Or Not receiver Or Not owner Or Not model Then Return Null
		Local named:TNamedSemanticType = TNamedSemanticType(receiver)
		If Not named Or Not named.symbol Then Return Null
		If named.symbol = owner Then Return named
		Local inheritance:TTypeInheritanceInfo = model.InheritanceInfo(named.symbol)
		If Not inheritance Then Return Null
		Local substitutions:TMap = TypeSubstitutions(named)
		For Local edge:TInheritanceEdge = EachIn inheritance.baseEdges + inheritance.interfaceEdges
			If Not edge Then Continue
			Local inheritedType:TSemanticType = TGenericRoutineInference.Substitute(edge.semanticType, substitutions)
			Local found:TNamedSemanticType = ConstructedOwnerType(inheritedType, owner, model, depth + 1)
			If found Then Return found
		Next
		Return Null
	End Function

	Function TypeSubstitutions:TMap(named:TNamedSemanticType)
		Local result:TMap = New TMap
		If Not named Or Not named.symbol Or Not named.symbol.memberScope Then Return result
		Local typeParameters:TSymbol[]
		For Local candidate:TSymbol = EachIn named.symbol.memberScope.declaredSymbols
			If candidate.kind = SYMBOL_TYPE_PARAMETER Then typeParameters :+ [candidate]
		Next
		For Local index:Int = 0 Until Min(typeParameters.length, named.typeArguments.length)
			result.Insert(typeParameters[index], named.typeArguments[index])
		Next
		Return result
	End Function
End Type

Type TCanonicalSpecializationKey
	Field templateIdentity:TGenericTemplateIdentity
	Field containingTypeArguments:TTemplateTypeReference[] = New TTemplateTypeReference[0]
	Field typeArguments:TTemplateTypeReference[] = New TTemplateTypeReference[0]
	Field languageIdentityConfiguration:String
	' Keys are fully populated before registry insertion and immutable after it.
	Field cachedCanonicalName:String

	Method CanonicalName:String()
		If cachedCanonicalName.length Then Return cachedCanonicalName
		Local result:String = templateIdentity.StableName()
		If containingTypeArguments.length Then
			result :+ "{"
			For Local index:Int = 0 Until containingTypeArguments.length
				If index Then result :+ ","
				result :+ containingTypeArguments[index].CanonicalName()
			Next
			result :+ "}"
		End If
		result :+ "<"
		For Local index:Int = 0 Until typeArguments.length
			If index Then result :+ ","
			result :+ typeArguments[index].CanonicalName()
		Next
		cachedCanonicalName = result + ">[" + languageIdentityConfiguration.ToLower() + "]"
		Return cachedCanonicalName
	End Method
End Type

Type TGenericSpecializationRequestSite
	Field requestingUnit:String
	Field reason:Int
	Field source:TTemplateSourceLocation
	' Request sites are populated before AddRequest and immutable thereafter.
	Field cachedCanonicalName:String

	Method CanonicalName:String()
		If cachedCanonicalName.length Then Return cachedCanonicalName
		Local result:String = requestingUnit.ToLower() + "|" + ReasonName()
		If source Then result :+ "|" + source.path + ":" + source.start + ":" + source.length
		cachedCanonicalName = result
		Return cachedCanonicalName
	End Method

	Method ReasonName:String()
		Select reason
			Case GENERIC_REQUEST_TYPE_USE Return "type-use"
			Case GENERIC_REQUEST_ALLOCATION Return "allocation"
			Case GENERIC_REQUEST_MEMBER_CALL Return "member-call"
			Case GENERIC_REQUEST_SIGNATURE Return "signature"
			Case GENERIC_REQUEST_TRANSITIVE Return "transitive-template"
			Case GENERIC_REQUEST_INHERITANCE Return "inheritance"
			Case GENERIC_REQUEST_INTERFACE Return "interface"
			Case GENERIC_REQUEST_ROUTINE_CALL Return "routine-call"
			Case GENERIC_REQUEST_LAYOUT Return "layout"
			Case GENERIC_REQUEST_INTERFACE_METHOD_IMPLEMENTATION Return "interface-method-implementation"
			Case GENERIC_REQUEST_ABSTRACT_METHOD_IMPLEMENTATION Return "abstract-method-implementation"
			Case GENERIC_REQUEST_ABI_REFERENCE Return "abi-reference"
			Case GENERIC_REQUEST_INITIALIZATION Return "initialization"
		End Select
		Return "unknown"
	End Method
End Type

Type TGenericSpecializationEdge
	Field source:TGenericSpecializationNode
	Field target:TGenericSpecializationNode
	Field request:TGenericSpecializationRequestSite
	' Edges are populated before AddEdge and immutable thereafter.
	Field cachedCanonicalName:String

	Method CanonicalName:String()
		If Not cachedCanonicalName.length Then cachedCanonicalName = source.key.CanonicalName() + "->" + target.key.CanonicalName() + "|" + request.CanonicalName()
		Return cachedCanonicalName
	End Method
End Type

Type TGenericSpecializationNode
	Field artifact:TGenericTemplateArtifact
	' Ordinary bases have a runtime ABI, but no canonical specialization node.
	Field ordinaryBase:TCompilerGenericOrdinaryBase
	Field configuration:TCompilerGenericConfiguration
	Field key:TCanonicalSpecializationKey
	Field identityDigest:String
	Field readableAbiName:String
	Field state:Int = GENERIC_SPECIALIZATION_DECLARED
	Field requests:TGenericSpecializationRequestSite[] = New TGenericSpecializationRequestSite[0]
	Field outgoing:TGenericSpecializationEdge[] = New TGenericSpecializationEdge[0]
	Field incoming:TGenericSpecializationEdge[] = New TGenericSpecializationEdge[0]
	Field requestsByName:TStringMap = New TStringMap
	Field outgoingByName:TStringMap = New TStringMap
	Field incomingByName:TStringMap = New TStringMap
	Field declarationOwner:String = "application-generics"
	Field implementationOwner:String = "application-generics"
	Field generatedUnit:String
	Field generatedObject:String
	Field cacheKey:String
	Field deferredBindingRevision:String
	Field applicationSourceOwned:Int
	' Application-owned quoted sources are not nominal modules. Their ordinary
	' declarations live in the quoted source header rather than a synthetic
	' application.mod hierarchy. The primary application source has no separate
	' header and therefore leaves this path empty.
	Field definingSourceUnitPath:String
	' Ordinary Struct arguments declared by quoted application sources retain
	' their physical layout owner separately from their canonical nominal
	' identity. This is application-plan metadata and is never serialized into
	' a published generic template.
	Field runtimeStructSourceUnits:TStringMap
	Field referenceScc:String
	Field debugInstrumentation:Int
	Field expansionDepth:Int = -1
	' Most generic Type methods remain eagerly specialized.  A method proven to
	' allocate a strictly larger closed form of its own Type is deferred until a
	' concrete call requests that exact closed body, preventing infinite
	' polymorphic-recursive specialization while preserving complete class slots.
	Field deferredMethodSignatures:TStringMap = New TStringMap
	Field requiredMethodSignatures:TStringMap = New TStringMap
	' Expansion revisits a node only when a newly required deferred method can
	' expose additional references. Avoid rebuilding and sorting a textual
	' processing identity on every registry scan.
	Field requiredMethodRevision:Int
	Field processedRequiredMethodRevision:Int = -1

	Method DeferMethod(signatureKey:String)
		If signatureKey.length Then deferredMethodSignatures.Insert(signatureKey, signatureKey)
	End Method

	Method RequireMethod(signatureKey:String)
		If Not signatureKey.length Or requiredMethodSignatures.Contains(signatureKey) Then Return
		requiredMethodSignatures.Insert(signatureKey, signatureKey)
		requiredMethodRevision :+ 1
	End Method

	Method IsMethodDeferred:Int(signatureKey:String)
		Return signatureKey.length And deferredMethodSignatures.Contains(signatureKey)
	End Method

	Method IsMethodRequired:Int(signatureKey:String)
		Return signatureKey.length And requiredMethodSignatures.Contains(signatureKey)
	End Method

	Method IsAbiReferenceOnly:Int()
		If Not requests.length Then Return False
		For Local request:TGenericSpecializationRequestSite = EachIn requests
			If Not request Or request.reason <> GENERIC_REQUEST_ABI_REFERENCE Then Return False
		Next
		Return True
	End Method

	Method AddRequest(request:TGenericSpecializationRequestSite)
		If Not request Then Return
		Local name:String = request.CanonicalName()
		If requestsByName.Contains(name) Then Return
		requestsByName.Insert(name, request)
		requests :+ [request]
	End Method

	Method AddEdge(edge:TGenericSpecializationEdge)
		If Not edge Then Return
		Local name:String = edge.CanonicalName()
		If outgoingByName.Contains(name) Then Return
		outgoingByName.Insert(name, edge)
		outgoing :+ [edge]
	End Method

	Method AddIncomingEdge(edge:TGenericSpecializationEdge)
		If Not edge Then Return
		Local name:String = edge.CanonicalName()
		If incomingByName.Contains(name) Then Return
		incomingByName.Insert(name, edge)
		incoming :+ [edge]
	End Method

	Method SortIncomingEdges()
		For Local index:Int = 1 Until incoming.length
			Local value:TGenericSpecializationEdge = incoming[index]
			Local position:Int = index - 1
			While position >= 0 And incoming[position].CanonicalName() > value.CanonicalName()
				incoming[position + 1] = incoming[position]
				position :- 1
			Wend
			incoming[position + 1] = value
		Next
	End Method

	Method SortRequests()
		For Local index:Int = 1 Until requests.length
			Local value:TGenericSpecializationRequestSite = requests[index]
			Local position:Int = index - 1
			While position >= 0 And requests[position].CanonicalName() > value.CanonicalName()
				requests[position + 1] = requests[position]
				position :- 1
			Wend
			requests[position + 1] = value
		Next
	End Method

	Method SortEdges()
		For Local index:Int = 1 Until outgoing.length
			Local value:TGenericSpecializationEdge = outgoing[index]
			Local position:Int = index - 1
			While position >= 0 And outgoing[position].CanonicalName() > value.CanonicalName()
				outgoing[position + 1] = outgoing[position]
				position :- 1
			Wend
			outgoing[position + 1] = value
		Next
	End Method
End Type

Type TGenericSpecializationRegistry
	Field configuration:TCompilerGenericConfiguration
	Field nodesByKey:TStringMap = New TStringMap
	Field nodes:TGenericSpecializationNode[] = New TGenericSpecializationNode[0]
	Field diagnostics:TCompilerDiagnostic[] = New TCompilerDiagnostic[0]
	Field cycleIndexes:TMap
	Field cycleLowLinks:TMap
	Field cycleOnStack:TMap
	Field cycleStack:TGenericSpecializationNode[]
	Field cycleNextIndex:Int
	Field cycleValid:Int

	Function Create:TGenericSpecializationRegistry(configuration:TCompilerGenericConfiguration)
		Local result:TGenericSpecializationRegistry = New TGenericSpecializationRegistry
		result.configuration = configuration
		Return result
	End Function

	Method Request:TGenericSpecializationNode(artifact:TGenericTemplateArtifact, typeArguments:TTemplateTypeReference[], request:TGenericSpecializationRequestSite, containingTypeArguments:TTemplateTypeReference[] = Null)
		If Not artifact Or Not artifact.identity Then
			AddDiagnostic("BMXC3001", TBccMessages.GenericSpecializationRequestTemplateArtifact())
			Return Null
		End If
		If artifact.formatVersion < GENERIC_TEMPLATE_MIN_READ_VERSION Or artifact.formatVersion > GENERIC_TEMPLATE_FORMAT_VERSION Then
			AddDiagnostic("BMXC3002", TBccMessages.GenericTemplateUsesUnsupportedArtifactVersion(artifact.identity.StableName(), artifact.formatVersion))
			Return Null
		End If
		If typeArguments.length <> artifact.parameters.length Then
			AddDiagnostic("BMXC3003", TBccMessages.GenericTemplateExpectsTypeArgumentsButReceived(artifact.identity.StableName(), artifact.parameters.length, typeArguments.length))
			Return Null
		End If
		If containingTypeArguments.length <> artifact.containingParameters.length Then
			AddDiagnostic("BMXC3003", TBccMessages.GenericTemplateExpectsContainingTypeArgumentsButReceived(artifact.identity.StableName(), artifact.containingParameters.length, containingTypeArguments.length))
			Return Null
		End If
		For Local argument:TTemplateTypeReference = EachIn typeArguments
			If Not argument Then
				AddDiagnostic("BMXC3003", TBccMessages.GenericTemplateReceivedUnresolvedTypeArgument(artifact.identity.StableName()))
				Return Null
			End If
		Next
		If Not CapabilitiesSatisfied(artifact.parameters, typeArguments, artifact.identity.StableName()) Then Return Null
		If Not CapabilitiesSatisfied(artifact.containingParameters, containingTypeArguments, artifact.identity.StableName()) Then Return Null
		Local key:TCanonicalSpecializationKey = New TCanonicalSpecializationKey
		key.templateIdentity = artifact.identity
		key.containingTypeArguments = containingTypeArguments
		key.typeArguments = typeArguments
		If configuration Then key.languageIdentityConfiguration = configuration.SemanticIdentityConfiguration()
		Local canonicalName:String = key.CanonicalName()
		Local existing:TGenericSpecializationNode = TGenericSpecializationNode(nodesByKey.ValueForKey(canonicalName))
		If existing Then
			If existing.artifact.EffectiveContentRevision() <> artifact.EffectiveContentRevision() Then
				AddDiagnostic("BMXC3004", TBccMessages.GenericSpecializationRequestedConflictingTemplateContentRevisions(canonicalName, existing.artifact.EffectiveContentRevision(), artifact.EffectiveContentRevision()))
				existing.state = GENERIC_SPECIALIZATION_FAILED
			End If
			existing.AddRequest(request)
			Return existing
		End If
		Local result:TGenericSpecializationNode = New TGenericSpecializationNode
		result.artifact = artifact
		result.configuration = configuration
		result.key = key
		result.identityDigest = TCompilerStableDigest.Sha256(canonicalName)
		result.readableAbiName = ReadableAbiName(result)
		result.cacheKey = CacheKey(result)
		result.generatedUnit = GeneratedUnitPath(result)
		result.generatedObject = GENERIC_SPECIALIZATION_OUTPUT_DIRECTORY + "/objects/" + result.cacheKey + ".o"
		If configuration Then result.debugInstrumentation = configuration.debugInstrumentation
		result.AddRequest(request)
		nodesByKey.Insert(canonicalName, result)
		InsertNode(result, canonicalName)
		Return result
	End Method

	Method CapabilitiesSatisfied:Int(parameters:TGenericTemplateParameter[], arguments:TTemplateTypeReference[], templateName:String)
		For Local index:Int = 0 Until Min(parameters.length, arguments.length)
			Local required:Int = parameters[index].capability
			If Not required Then Continue
			Local argument:TTemplateTypeReference = arguments[index]
			If argument And argument.kind = TEMPLATE_TYPE_PARAMETER Then Continue
			Local actual:Int
			If argument And argument.kind = TEMPLATE_TYPE_BUILTIN Then actual = TGenericCapabilityRules.KindForName(argument.symbolName)
			If Not TGenericCapabilityRules.HasCapability(actual, required) Then
				Local capabilityName:String = TGenericCapabilityRules.Name(required)
				Local argumentName:String = "<missing>"
				If argument Then argumentName = argument.CanonicalName()
				AddDiagnostic("BMXC3093", TBccMessages.GenericTemplateTypeArgumentNotSatisfy(templateName, argumentName, capabilityName, parameters[index].name))
				Return False
			End If
		Next
		Return True
	End Method

	Method AddEdge:TGenericSpecializationEdge(source:TGenericSpecializationNode, target:TGenericSpecializationNode, request:TGenericSpecializationRequestSite)
		If Not source Or Not target Then Return Null
		Local edge:TGenericSpecializationEdge = New TGenericSpecializationEdge
		edge.source = source
		edge.target = target
		edge.request = request
		source.AddEdge(edge)
		target.AddIncomingEdge(edge)
		If source = target Then
			If Not request Or request.reason <> GENERIC_REQUEST_LAYOUT Then
				source.referenceScc = TCompilerStableDigest.Sha256(source.key.CanonicalName())
			End If
		End If
		Return edge
	End Method

	Method FinalizeOrdering()
		For Local node:TGenericSpecializationNode = EachIn nodes
			node.SortRequests()
			node.SortEdges()
			node.SortIncomingEdges()
		Next
	End Method

	Method ValidateCycles:Int()
		cycleIndexes = New TMap
		cycleLowLinks = New TMap
		cycleOnStack = New TMap
		cycleStack = New TGenericSpecializationNode[0]
		cycleNextIndex = 0
		cycleValid = True
		For Local node:TGenericSpecializationNode = EachIn nodes
			If Not cycleIndexes.Contains(node) Then StrongConnect(node)
		Next
		Local result:Int = cycleValid
		cycleIndexes = Null
		cycleLowLinks = Null
		cycleOnStack = Null
		cycleStack = New TGenericSpecializationNode[0]
		Return result
	End Method

	Method StrongConnect(node:TGenericSpecializationNode)
		Local nodeIndex:Int = cycleNextIndex
		cycleNextIndex :+ 1
		cycleIndexes.Insert(node, String(nodeIndex))
		cycleLowLinks.Insert(node, String(nodeIndex))
		cycleStack :+ [node]
		cycleOnStack.Insert(node, node)

		For Local edge:TGenericSpecializationEdge = EachIn node.outgoing
			If Not edge Or Not edge.target Then Continue
			Local target:TGenericSpecializationNode = edge.target
			If Not cycleIndexes.Contains(target) Then
				StrongConnect(target)
				Local targetLowLink:Int = Int(String(cycleLowLinks.ValueForKey(target)))
				Local nodeLowLink:Int = Int(String(cycleLowLinks.ValueForKey(node)))
				If targetLowLink < nodeLowLink Then cycleLowLinks.Insert(node, String(targetLowLink))
			Else If cycleOnStack.Contains(target) Then
				Local targetIndex:Int = Int(String(cycleIndexes.ValueForKey(target)))
				Local nodeLowLink:Int = Int(String(cycleLowLinks.ValueForKey(node)))
				If targetIndex < nodeLowLink Then cycleLowLinks.Insert(node, String(targetIndex))
			End If
		Next

		If Int(String(cycleLowLinks.ValueForKey(node))) <> nodeIndex Then Return
		Local members:TGenericSpecializationNode[] = New TGenericSpecializationNode[0]
		While cycleStack.length
			Local lastIndex:Int = cycleStack.length - 1
			Local member:TGenericSpecializationNode = cycleStack[lastIndex]
			cycleStack = cycleStack[..lastIndex]
			cycleOnStack.Remove(member)
			members :+ [member]
			If member = node Then Exit
		Wend
		ValidateCycleComponent(members)
	End Method

	Method ValidateCycleComponent(members:TGenericSpecializationNode[])
		If Not members.length Then Return
		Local selfCycle:Int
		If members.length = 1 Then
			For Local edge:TGenericSpecializationEdge = EachIn members[0].outgoing
				If edge.target = members[0] Then selfCycle = True; Exit
			Next
			If Not selfCycle Then Return
		End If
		Local identities:String[] = New String[members.length]
		For Local index:Int = 0 Until members.length
			identities[index] = members[index].key.CanonicalName()
		Next
		SortDependencyIdentities(identities)
		Local identity:String
		For Local value:String = EachIn identities
			If identity.length Then identity :+ "|"
			identity :+ value
		Next
		Local sccIdentity:String = TCompilerStableDigest.Sha256(identity)
		If CycleRequiresLayout(members) Then
			AddDiagnostic("BMXC3008", TBccMessages.GenericRecursiveValueSpecializationLayoutUnsupported(identity))
			For Local member:TGenericSpecializationNode = EachIn members
				member.state = GENERIC_SPECIALIZATION_FAILED
			Next
			cycleValid = False
		Else If CycleRequiresInitialization(members) Then
			AddDiagnostic("BMXC3091", TBccMessages.GenericCyclicGenericStaticInitializationUnsupported(identity))
			For Local member:TGenericSpecializationNode = EachIn members
				member.state = GENERIC_SPECIALIZATION_FAILED
			Next
			cycleValid = False
		Else
			For Local member:TGenericSpecializationNode = EachIn members
				member.referenceScc = sccIdentity
			Next
		End If
	End Method

	Method CycleRequiresInitialization:Int(members:TGenericSpecializationNode[])
		Local memberKeys:TMap = New TMap
		For Local member:TGenericSpecializationNode = EachIn members
			memberKeys.Insert(member.key.CanonicalName(), member)
		Next
		For Local member:TGenericSpecializationNode = EachIn members
			For Local edge:TGenericSpecializationEdge = EachIn member.outgoing
				If edge And edge.request And edge.request.reason = GENERIC_REQUEST_INITIALIZATION And memberKeys.Contains(edge.target.key.CanonicalName()) Then Return True
			Next
		Next
		Return False
	End Method

	Method CycleRequiresLayout:Int(members:TGenericSpecializationNode[])
		Local memberKeys:TMap = New TMap
		For Local member:TGenericSpecializationNode = EachIn members
			memberKeys.Insert(member.key.CanonicalName(), member)
		Next
		For Local member:TGenericSpecializationNode = EachIn members
			For Local edge:TGenericSpecializationEdge = EachIn member.outgoing
				If edge And edge.request And edge.request.reason = GENERIC_REQUEST_LAYOUT And memberKeys.Contains(edge.target.key.CanonicalName()) Then Return True
			Next
		Next
		Return False
	End Method

	Method Reachable:Int(source:TGenericSpecializationNode, target:TGenericSpecializationNode, visited:TMap)
		If Not source Or Not target Then Return False
		If visited.Contains(source.key.CanonicalName()) Then Return False
		visited.Insert(source.key.CanonicalName(), source)
		For Local edge:TGenericSpecializationEdge = EachIn source.outgoing
			If edge.target = target Then Return True
			If Reachable(edge.target, target, visited) Then Return True
		Next
		Return False
	End Method

	Method Manifest:String()
		FinalizeOrdering()
		Local result:TStringBuilder = New TStringBuilder(4096)
		result.Append("generic-specializations ").Append(GENERIC_SPECIALIZATION_MANIFEST_VERSION).Append("~n")
		For Local node:TGenericSpecializationNode = EachIn nodes
			result.Append("specialization ").Append(node.identityDigest).Append("~n")
			result.Append("  key ").Append(node.key.CanonicalName()).Append("~n")
			result.Append("  template ").Append(node.artifact.identity.StableName()).Append("~n")
			result.Append("  content-revision ").Append(node.artifact.EffectiveContentRevision()).Append("~n")
			result.Append("  containing-arguments")
			For Local argument:TTemplateTypeReference = EachIn node.key.containingTypeArguments
				result.Append(" ").Append(argument.CanonicalName())
			Next
			result.Append("~n")
			result.Append("  arguments")
			For Local argument:TTemplateTypeReference = EachIn node.key.typeArguments
				result.Append(" ").Append(argument.CanonicalName())
			Next
			result.Append("~n")
			result.Append("  declaration-owner ").Append(node.declarationOwner).Append("~n")
			result.Append("  implementation-owner ").Append(node.implementationOwner).Append("~n")
			result.Append("  generated-unit ").Append(node.generatedUnit).Append("~n")
			result.Append("  generated-object ").Append(node.generatedObject).Append("~n")
			result.Append("  cache-key ").Append(node.cacheKey).Append("~n")
			If node.referenceScc.length Then result.Append("  reference-scc ").Append(node.referenceScc).Append("~n")
			For Local signatureKey:String = EachIn RequiredDeferredMethods(node)
				result.Append("  required-method ").Append(signatureKey).Append("~n")
			Next
			For Local request:TGenericSpecializationRequestSite = EachIn node.requests
				result.Append("  request ").Append(request.CanonicalName()).Append("~n")
			Next
			For Local edge:TGenericSpecializationEdge = EachIn node.outgoing
				result.Append("  edge ").Append(edge.target.identityDigest).Append(" ").Append(edge.request.CanonicalName()).Append("~n")
			Next
		Next
		Return result.ToString()
	End Method

	Method CacheKey:String(node:TGenericSpecializationNode)
		Local value:TStringBuilder = New TStringBuilder(256)
		value.Append("cache-format=2|template=").Append(node.artifact.EffectiveContentRevision())
		value.Append("|specialization=").Append(node.key.CanonicalName())
		AppendRuntimeEqualityAbis(value, node.key)
		If node.applicationSourceOwned Then value.Append("|application-source-owned=1")
		If node.definingSourceUnitPath.length Then value.Append("|defining-source-unit=").Append(node.definingSourceUnitPath.ToLower())
		For Local sourceUnit:String = EachIn RuntimeStructSourceUnitIdentities(node)
			value.Append("|runtime-struct-source-unit=").Append(sourceUnit)
		Next
		If configuration Then value.Append("|").Append(configuration.CodeGenerationConfiguration())
		Return TCompilerStableDigest.Sha256(value.ToString())
	End Method

	Function GeneratedUnitPath:String(node:TGenericSpecializationNode)
		If Not node Then Return ""
		' The canonical identity controls the public ABI, but the C text also
		' varies with target, build mode, instrumentation and transitive layout.
		' The finalized code-generation key already hashes the canonical
		' specialization name together with every code-generation input. Keep the
		' full semantic identity in the manifest and ABI model, while addressing
		' physical sources by the same single key already used for their objects.
		Return GENERIC_SPECIALIZATION_OUTPUT_DIRECTORY + "/units/" + node.cacheKey + ".c"
	End Function

	' Final implementation identity includes every transitive specialization
	' whose ABI/layout can affect the generated unit. Initial request keys are
	' useful placeholders; only these closed keys may address object or backend
	' caches.
	Method FinalizeCacheKeys()
		Local finalizedUnits:TMap = New TMap
		For Local node:TGenericSpecializationNode = EachIn nodes
			Local previousUnit:String = node.generatedUnit
			Local dependencies:String[] = New String[0]
			Local visited:TMap = New TMap
			visited.Insert(DependencyIdentity(node), node)
			CollectDependencies(node, visited, dependencies)
			SortDependencyIdentities(dependencies)
			Local value:TStringBuilder = New TStringBuilder(512)
			value.Append("cache-format=2|template=").Append(node.artifact.EffectiveContentRevision())
			value.Append("|specialization=").Append(node.key.CanonicalName())
			AppendRuntimeEqualityAbis(value, node.key)
			If node.deferredBindingRevision.length Then value.Append("|deferred-bindings=").Append(node.deferredBindingRevision)
			If node.ordinaryBase Then value.Append("|ordinary-base=").Append(node.ordinaryBase.LayoutIdentity())
			If node.applicationSourceOwned Then value.Append("|application-source-owned=1")
			If node.definingSourceUnitPath.length Then value.Append("|defining-source-unit=").Append(node.definingSourceUnitPath.ToLower())
			For Local sourceUnit:String = EachIn RuntimeStructSourceUnitIdentities(node)
				value.Append("|runtime-struct-source-unit=").Append(sourceUnit)
			Next
			If configuration Then value.Append("|").Append(configuration.CodeGenerationConfiguration())
			For Local signatureKey:String = EachIn RequiredDeferredMethods(node)
				value.Append("|required-method=").Append(signatureKey)
			Next
			For Local dependency:String = EachIn dependencies
				value.Append("|dependency=").Append(dependency)
			Next
			node.cacheKey = TCompilerStableDigest.Sha256(value.ToString())
			node.generatedUnit = GeneratedUnitPath(node)
			node.generatedObject = GENERIC_SPECIALIZATION_OUTPUT_DIRECTORY + "/objects/" + node.cacheKey + ".o"
			If previousUnit <> node.generatedUnit Then finalizedUnits.Insert(previousUnit, node.generatedUnit)
		Next
		' Transitive request provenance is recorded while the graph is being
		' expanded, before dependency closure can produce the final cache key.
		' Retarget those request records to the finalized physical owner unit.
		For Local node:TGenericSpecializationNode = EachIn nodes
			For Local request:TGenericSpecializationRequestSite = EachIn node.requests
				Local finalizedUnit:String = String(finalizedUnits.ValueForKey(request.requestingUnit))
				If finalizedUnit.length Then request.requestingUnit = finalizedUnit
			Next
		Next
	End Method

	Function RequiredDeferredMethods:String[](node:TGenericSpecializationNode)
		Local result:String[] = New String[0]
		If Not node Then Return result
		For Local signatureKey:String = EachIn node.requiredMethodSignatures.Keys()
			If node.deferredMethodSignatures.Contains(signatureKey) Then result :+ [signatureKey]
		Next
		SortDependencyIdentities(result)
		Return result
	End Function

	Function RuntimeStructSourceUnitIdentities:String[](node:TGenericSpecializationNode)
		Local result:String[] = New String[0]
		If Not node Or Not node.runtimeStructSourceUnits Then Return result
		For Local key:String = EachIn node.runtimeStructSourceUnits.Keys()
			result :+ [key.ToLower() + "=" + String(node.runtimeStructSourceUnits.ValueForKey(key)).ToLower()]
		Next
		SortDependencyIdentities(result)
		Return result
	End Function

	Method CollectDependencies(source:TGenericSpecializationNode, visited:TMap, dependencies:String[] Var)
		For Local edge:TGenericSpecializationEdge = EachIn source.outgoing
			Local identity:String = DependencyIdentity(edge.target)
			If visited.Contains(identity) Then Continue
			visited.Insert(identity, edge.target)
			dependencies :+ [identity]
			CollectDependencies(edge.target, visited, dependencies)
		Next
	End Method

	Function DependencyIdentity:String(node:TGenericSpecializationNode)
		Local identity:String = node.key.CanonicalName() + "@" + node.artifact.EffectiveContentRevision()
		If node.ordinaryBase Then identity :+ "@" + node.ordinaryBase.LayoutIdentity()
		Local value:TStringBuilder = New TStringBuilder
		value.Append(identity)
		AppendRuntimeEqualityAbis(value, node.key)
		Return value.ToString()
	End Function

	Function AppendRuntimeEqualityAbis(value:TStringBuilder, key:TCanonicalSpecializationKey)
		For Local argument:TTemplateTypeReference = EachIn key.containingTypeArguments
			AppendRuntimeEqualityAbi(value, argument)
		Next
		For Local argument:TTemplateTypeReference = EachIn key.typeArguments
			AppendRuntimeEqualityAbi(value, argument)
		Next
	End Function

	Function AppendRuntimeEqualityAbi(value:TStringBuilder, argument:TTemplateTypeReference)
		If Not argument Then Return
		If argument.runtimeEqualityAbiName.length Then value.Append("|struct-equality=").Append(argument.runtimeEqualityAbiName)
		AppendRuntimeEqualityAbi(value, argument.elementType)
		For Local nested:TTemplateTypeReference = EachIn argument.arguments
			AppendRuntimeEqualityAbi(value, nested)
		Next
	End Function

	Function SortDependencyIdentities(values:String[])
		For Local index:Int = 1 Until values.length
			Local value:String = values[index]
			Local position:Int = index - 1
			While position >= 0 And values[position] > value
				values[position + 1] = values[position]
				position :- 1
			Wend
			values[position + 1] = value
		Next
	End Function

	Method ReadableAbiName:String(node:TGenericSpecializationNode)
		Return ReadableAbiNameFor(node.artifact, node.key, node.identityDigest)
	End Method

	Function ReadableAbiNameFor:String(artifact:TGenericTemplateArtifact, key:TCanonicalSpecializationKey, identityDigest:String)
		If Not artifact Or Not artifact.identity Or Not key Then Return ""
		' Module names are case-insensitive language identities.  Imported .i
		' snapshots normalize them, while a source request may retain display
		' casing; never let that presentation difference change C ownership.
		Local readable:String = artifact.identity.moduleName.ToLower() + "_" + artifact.identity.qualifiedName
		For Local argument:TTemplateTypeReference = EachIn key.containingTypeArguments
			readable :+ "_owner_" + argument.CanonicalName()
		Next
		For Local argument:TTemplateTypeReference = EachIn key.typeArguments
			readable :+ "_" + argument.CanonicalName()
		Next
		Return "bmx_gen_" + TCompilerAbiNamer.Sanitize(readable) + "_" + identityDigest[..32]
	End Function

	Method InsertNode(value:TGenericSpecializationNode, canonicalName:String)
		nodes :+ [value]
		Local position:Int = nodes.length - 2
		While position >= 0 And nodes[position].key.CanonicalName() > canonicalName
			nodes[position + 1] = nodes[position]
			position :- 1
		Wend
		nodes[position + 1] = value
	End Method

	Method AddDiagnostic(code:String, message:TLocalisedMessage)
		Local diagnostic:TCompilerDiagnostic = TCompilerDiagnostic.Create(code, message)
		For Local existing:TCompilerDiagnostic = EachIn diagnostics
			If existing.code = code And existing.message = diagnostic.message Then Return
		Next
		diagnostics :+ [diagnostic]
	End Method
End Type

Type TCompilerStableDigest
	Function Sha256:String(value:String)
		Local digest:TSHA256 = New TSHA256
		Return digest.Digest(value).ToLower()
	End Function

	Function Sha256MaterializedText:String(value:String)
		' Match SaveString(..., True), including any embedded zero bytes.
		Local length:Size_T
		Local bytes:Byte Ptr = value.ToUTF8String(length)
		Local digest:TSHA256 = New TSHA256
		If length Then digest.Update(bytes, Int(length))
		MemFree(bytes)
		Local result:Byte[] = New Byte[digest.OutBytes()]
		digest.Finish(result)
		Local hex:String = "0123456789abcdef"
		Local output:String
		For Local value:Byte = EachIn result
			output :+ Chr(hex[(Int(value) Shr 4) & 15]) + Chr(hex[Int(value) & 15])
		Next
		Return output
	End Function
End Type

Type TCompilerGenericFieldIr
	Field name:String
	Field abiName:String
	Field visibility:Int
	Field isReadOnly:Int
	Field metadata:TGenericTemplateMetadataEntry[] = New TGenericTemplateMetadataEntry[0]
	Field isThreadedGlobal:Int
	Field semanticType:TTemplateTypeReference
	Field initializer:TGenericTemplateNode
	Field source:TTemplateSourceLocation
	Field declaringSpecialization:TGenericSpecializationNode
	Field ordinaryOwner:String
End Type

Type TCompilerGenericClosureCaptureIr
	Field name:String
	Field abiName:String
	Field semanticType:TTemplateTypeReference
	Field isParameter:Int
	Field isSelf:Int
	Field isBoundReceiver:Int
	Field activationIdentity:String
	Field source:TTemplateSourceLocation
End Type

Type TCompilerGenericClosureEnvironmentIr
	Field abiName:String
	Field localName:String
	Field parent:TCompilerGenericClosureEnvironmentIr
	Field parentFieldName:String
	Field activationIdentity:String
	Field captures:TCompilerGenericClosureCaptureIr[] = New TCompilerGenericClosureCaptureIr[0]
	Field capturesByName:TStringMap = New TStringMap
End Type

Type TCompilerGenericCoverageFunction
	Field name:String
	Field source:TTemplateSourceLocation
End Type

Type TCompilerGenericCoverageFile
	Field path:String
	Field lines:Int[] = New Int[0]
	Field functions:TCompilerGenericCoverageFunction[] = New TCompilerGenericCoverageFunction[0]
End Type

Type TCompilerGenericMethodIr
	Field name:String
	Field debugName:String
	Field coverageName:String
	Field closureDebugOwnerName:String
	Field abiName:String
	Field signatureKey:String
	Field slotName:String
	Field visibility:Int
	Field metadata:TGenericTemplateMetadataEntry[] = New TGenericTemplateMetadataEntry[0]
	Field returnType:TTemplateTypeReference
	Field receiverType:TTemplateTypeReference
	Field receiverIsStruct:Int
	Field isStatic:Int
	Field isTypeFunction:Int
	Field parameters:TGenericTemplateValueParameter[] = New TGenericTemplateValueParameter[0]
	Field body:TGenericTemplateNode
	Field source:TTemplateSourceLocation
	Field declaringSpecialization:TGenericSpecializationNode
	Field ordinaryOwner:String
	Field ordinarySlotIndex:Int = -1
	Field delegatedConstructor:TCompilerGenericMethodIr
	Field delegatedConstructorSpecialization:TGenericSpecializationNode
	Field delegationArguments:TGenericTemplateNode[] = New TGenericTemplateNode[0]
	' A parameterized constructor inherited without a derived declaration needs
	' a derived allocation helper whose initializer forwards the same closed
	' arguments into the selected base initializer.
	Field isInheritedConstructorForwarder:Int
	Field ordinaryConstructorAbiName:String
	Field ordinaryConstructorOwner:String
	Field localRoutineOwnerAbiName:String
	Field interfaceMethodKind:Int
	Field incomingClosureEnvironment:TCompilerGenericClosureEnvironmentIr
	Field closureEnvironment:TCompilerGenericClosureEnvironmentIr
	Field activationClosureEnvironments:TStringMap = New TStringMap
	Field closureEnvironments:TCompilerGenericClosureEnvironmentIr[] = New TCompilerGenericClosureEnvironmentIr[0]
	Field closureCaptures:TCompilerGenericClosureCaptureIr[] = New TCompilerGenericClosureCaptureIr[0]
	Field isClosureInvoke:Int
	Field isDeferredStub:Int
	Field isDestructor:Int
	Field isIteratorRoutine:Int
	Field iteratorOwnsResources:Int
	Field iteratorRetainedCleanupIdentities:TMap = New TMap
	Field iteratorStateAbiName:String
	Field iteratorStateExpression:String
	Field iteratorSelfExpression:String
End Type

Type TCompilerGenericOrdinaryBase
	Field abiName:String
	Field fields:TCompilerGenericFieldIr[]
	Field methods:TCompilerGenericMethodIr[]
	Field constructors:TCompilerGenericMethodIr[]

	Method LayoutIdentity:String()
		Local result:TStringBuilder = New TStringBuilder
		result.Append(abiName)
		For Local fieldIr:TCompilerGenericFieldIr = EachIn fields
			result.Append("|field:").Append(fieldIr.abiName).Append(":").Append(fieldIr.semanticType.CanonicalName())
			result.Append(":").Append(fieldIr.semanticType.runtimeAbiName)
		Next
		For Local methodIr:TCompilerGenericMethodIr = EachIn methods
			result.Append("|slot:").Append(methodIr.ordinaryOwner).Append(":").Append(methodIr.slotName).Append(":").Append(methodIr.signatureKey)
		Next
		For Local constructor:TCompilerGenericMethodIr = EachIn constructors
			result.Append("|constructor:").Append(constructor.ordinaryConstructorAbiName).Append(":").Append(constructor.signatureKey)
		Next
		Return TCompilerStableDigest.Sha256(result.ToString())
	End Method
End Type

Type TCompilerGenericSpecializationIr
	Field specialization:TGenericSpecializationNode
	Field isRoutine:Int
	Field isInterface:Int
	Field isStruct:Int
	Field routine:TCompilerGenericMethodIr
	Field baseSpecialization:TGenericSpecializationNode
	Field ordinaryBase:TCompilerGenericOrdinaryBase
	Field inheritedInterfaces:TGenericSpecializationNode[] = New TGenericSpecializationNode[0]
	' Closed ordinary Interface parents have published runtime ABIs but no
	' specialization graph node. Retain them separately so typed IR can link the
	' mixed generic/ordinary inheritance graph without changing template identity.
	Field inheritedRuntimeInterfaces:TTemplateTypeReference[] = New TTemplateTypeReference[0]
	Field fields:TCompilerGenericFieldIr[] = New TCompilerGenericFieldIr[0]
	Field staticFields:TCompilerGenericFieldIr[] = New TCompilerGenericFieldIr[0]
	Field methods:TCompilerGenericMethodIr[] = New TCompilerGenericMethodIr[0]
	Field constructor:TCompilerGenericMethodIr
	Field constructors:TCompilerGenericMethodIr[] = New TCompilerGenericMethodIr[0]
	Field declaredFieldStart:Int
	Field declaredFieldCount:Int
	Field implementedInterfaces:TGenericSpecializationNode[] = New TGenericSpecializationNode[0]
	Field implementedRuntimeInterfaces:TTemplateTypeReference[] = New TTemplateTypeReference[0]
	Field referencedSpecializations:TGenericSpecializationNode[] = New TGenericSpecializationNode[0]
	' Closed direct method bodies selected by an Interface-owned routine
	' dispatcher. They are also ordinary referenced specializations, but this
	' narrower list retains the semantic ownership of the dispatch edges.
	Field dispatcherImplementations:TGenericSpecializationNode[] = New TGenericSpecializationNode[0]
	' Closed dispatchers which select this routine as an implementation.  The
	' implementation unit owns the adapters and module-registration hook.
	Field dynamicDispatchers:TGenericSpecializationNode[] = New TGenericSpecializationNode[0]
	Field referencedTypesByCanonicalName:TStringMap = New TStringMap
	Field coverageFiles:TCompilerGenericCoverageFile[] = New TCompilerGenericCoverageFile[0]

	Method Dump:String()
		Local result:String = "generic-specialization " + specialization.identityDigest + " " + specialization.key.CanonicalName() + "~n"
		result :+ "  class " + specialization.readableAbiName + "~n"
		For Local referenced:TGenericSpecializationNode = EachIn referencedSpecializations
			result :+ "  reference " + referenced.identityDigest + " " + referenced.readableAbiName + "~n"
		Next
		For Local irField:TCompilerGenericFieldIr = EachIn fields
			result :+ "  field " + irField.name + ":" + irField.semanticType.CanonicalName() + " [" + irField.abiName + "]~n"
		Next
		For Local irField:TCompilerGenericFieldIr = EachIn staticFields
			result :+ "  static " + irField.name + ":" + irField.semanticType.CanonicalName() + " [" + irField.abiName + "]"
			If irField.isThreadedGlobal Then result :+ " [threaded]"
			result :+ "~n"
		Next
		For Local irMethod:TCompilerGenericMethodIr = EachIn methods
			result :+ "  method " + irMethod.name + ":" + irMethod.returnType.CanonicalName() + " [" + irMethod.abiName + "]~n"
			If irMethod.closureEnvironment Then result :+ "    closure-environment " + irMethod.closureEnvironment.abiName + " captures " + irMethod.closureEnvironment.captures.length + "~n"
		Next
		If routine And routine.closureEnvironment Then result :+ "  closure-environment " + routine.closureEnvironment.abiName + " captures " + routine.closureEnvironment.captures.length + "~n"
		If routine And specialization And specialization.artifact And (specialization.artifact.typeDeclarationKind = GENERIC_TYPE_DECLARATION_INTERFACE Or (specialization.artifact.isMethod And Not routine.body)) Then
			result :+ "  dynamic-registration " + routine.abiName + "_register_dynamic~n"
		End If
		For Local dispatcher:TGenericSpecializationNode = EachIn dynamicDispatchers
			result :+ "  dynamic-implementation " + dispatcher.identityDigest + " owner " + specialization.implementationOwner + " hook " + TGenericSpecializationSupport.DynamicImplementationRegistrationName(Self) + "~n"
		Next
		For Local coverageFile:TCompilerGenericCoverageFile = EachIn coverageFiles
			result :+ "  coverage-file " + coverageFile.path + "~n"
			For Local line:Int = EachIn coverageFile.lines
				result :+ "    coverage-line " + line + "~n"
			Next
			For Local coverageFunction:TCompilerGenericCoverageFunction = EachIn coverageFile.functions
				result :+ "    coverage-function " + coverageFunction.source.line + " " + coverageFunction.name + "~n"
			Next
		Next
		Return result
	End Method
End Type

Type TGenericSpecializationSupport
	Function ContainsTemplateNodeKind:Int(node:TGenericTemplateNode, kind:Int)
		If Not node Then Return False
		If node.kind = kind Then Return True
		For Local child:TGenericTemplateNode = EachIn node.children
			If ContainsTemplateNodeKind(child, kind) Then Return True
		Next
		Return False
	End Function

	Function ContainsImplicitSelfMember:Int(node:TGenericTemplateNode)
		If Not node Then Return False
		If node.kind = TEMPLATE_NODE_MEMBER And Not node.children.length Then Return True
		For Local child:TGenericTemplateNode = EachIn node.children
			If ContainsImplicitSelfMember(child) Then Return True
		Next
		Return False
	End Function

	Function CollectDeclaredLocalNames(node:TGenericTemplateNode, names:TMap)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_DECLARATION And Not IsRoutineGlobal(node) And node.valueText.length Then names.Insert(node.valueText.ToLower(), node)
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectDeclaredLocalNames(child, names)
		Next
	End Function

	Function InnermostActivationContainingSource:TGenericTemplateNode(node:TGenericTemplateNode, source:TTemplateSourceLocation)
		If Not node Or Not source Or node.kind = TEMPLATE_NODE_FUNCTION_LITERAL Then Return Null
		Local result:TGenericTemplateNode
		If IsClosureActivationNode(node) And SourceContains(node.source, source) Then result = node
		For Local child:TGenericTemplateNode = EachIn node.children
			Local nested:TGenericTemplateNode = InnermostActivationContainingSource(child, source)
			If nested Then result = nested
		Next
		Return result
	End Function

	Function IsClosureActivationNode:Int(node:TGenericTemplateNode)
		Return node And (node.kind = TEMPLATE_NODE_LOOP Or (node.kind = TEMPLATE_NODE_BLOCK And node.valueText = "catch-clause"))
	End Function

	Function SourceContains:Int(container:TTemplateSourceLocation, value:TTemplateSourceLocation)
		If Not container Or Not value Then Return False
		If container.path.length And value.path.length And container.path.ToLower() <> value.path.ToLower() Then Return False
		Return value.start >= container.start And value.start < container.start + container.length
	End Function

	Function CollectLocalRoutineCaptureNodes(node:TGenericTemplateNode, localNames:TMap, captures:TGenericTemplateNode[] Var, seen:TMap)
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_NAME And Not node.identity.length And Not localNames.Contains(node.valueText.ToLower()) And Not seen.Contains(node.valueText.ToLower()) Then
			seen.Insert(node.valueText.ToLower(), node)
			Local capture:TGenericTemplateNode = New TGenericTemplateNode
			capture.kind = TEMPLATE_NODE_DECLARATION
			capture.identity = PARAMETER_PASS_VAR
			capture.valueText = "capture:outer:" + node.valueText
			capture.semanticType = node.semanticType
			capture.source = node.source
			captures :+ [capture]
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			CollectLocalRoutineCaptureNodes(child, localNames, captures, seen)
		Next
	End Function

	Function AppendLocalRoutineCaptureArguments(node:TGenericTemplateNode, routineIdentity:String, captures:TGenericTemplateNode[])
		If Not node Then Return
		If node.kind = TEMPLATE_NODE_CALL And node.children.length And node.children[0].kind = TEMPLATE_NODE_BLOCK And node.children[0].identity = routineIdentity Then
			Local reference:TGenericTemplateNode = node.children[0]
			For Local capture:TGenericTemplateNode = EachIn captures
				reference.children :+ [capture]
				Local argument:TGenericTemplateNode = New TGenericTemplateNode
				argument.semanticType = capture.semanticType
				argument.source = node.source
				If capture.valueText = "capture:self" Then
					argument.kind = TEMPLATE_NODE_SELF
					argument.valueText = "self"
				Else
					argument.kind = TEMPLATE_NODE_NAME
					argument.valueText = capture.valueText[14..]
				End If
				node.children :+ [argument]
			Next
		End If
		For Local child:TGenericTemplateNode = EachIn node.children
			AppendLocalRoutineCaptureArguments(child, routineIdentity, captures)
		Next
	End Function

	Function IsRoutineGlobal:Int(node:TGenericTemplateNode)
		Return node And node.identity.StartsWith("routine-global:")
	End Function

	Function DynamicImplementationRegistrationName:String(ir:TCompilerGenericSpecializationIr)
		If Not ir Or Not ir.routine Then Return ""
		Return ir.routine.abiName + "_register_implementation"
	End Function

	Function ScalarNumericType:Int(value:TTemplateTypeReference)
		If Not value Or value.kind <> TEMPLATE_TYPE_BUILTIN Then Return False
		Return TGenericCapabilityRules.HasCapability(TGenericCapabilityRules.KindForName(value.symbolName), GENERIC_CAPABILITY_NUMERIC)
	End Function
End Type
