' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Type TCompilerStructComparisonField
	Field cName:String
	Field nestedStruct:String
	Field staticLength:Long
	Field isString:Int
	Field isFloat:Int
	Field hashFloatBytes:Int
	Field isPointer:Int
	Field isObject:Int
End Type

Type TCompilerStructComparison
	Function HelperName:String(structTag:String, ordering:Int, inequality:Int = False)
		If ordering Then Return structTag + "_DefaultCompare"
		If inequality Then Return structTag + "_DefaultNotEquals"
		Return structTag + "_DefaultEquals"
	End Function

	Function Prototype:String(structTag:String, ordering:Int, inequality:Int = False)
		Return "int " + HelperName(structTag, ordering, inequality) + "(struct " + structTag + " left, struct " + structTag + " right)"
	End Function

	Function HashName:String(structTag:String)
		Return structTag + "_DefaultHashCode"
	End Function

	Function HashPrototype:String(structTag:String)
		Return "uint32_t " + HashName(structTag) + "(struct " + structTag + " value)"
	End Function

	Function HashImplementation:String(structTag:String, members:TCompilerStructComparisonField[], customEquality:Int, customHash:String, embedded:Int)
		Local result:String = HashPrototype(structTag) + " {~n    (void)value;~n"
		If customEquality And customHash.length Then Return result + "    return " + customHash + "(&value);~n}~n"
		' A custom equality operator can make any two field layouts equal.
		If customEquality Then Return result + "    return 0;~n}~n"
		result :+ "    uint32_t hash = 2166136261u;~n"
		For Local member:TCompilerStructComparisonField = EachIn members
			Local memberValue:String = "value." + member.cName
			Local indent:String = "    "
			If member.staticLength Then
				result :+ "    for (size_t i = 0; i < " + member.staticLength + "; ++i) {~n"
				memberValue :+ "[i]"
				indent = "        "
			End If
			Local memberHash:String
			If member.nestedStruct.length Then
				memberHash = HashName(member.nestedStruct) + "(" + memberValue + ")"
			Else If member.isString Then
				If embedded Then memberHash = "bmx_embedded_string_hash(" + memberValue + ")" Else memberHash = "bbStringHash(" + memberValue + ")"
			Else If member.isFloat Then
				If member.hashFloatBytes Then
					' Equal signed zeros must hash alike.
					result :+ indent + "if (" + memberValue + " != 0) {~n"
					result :+ indent + "    const unsigned char *bytes = (const unsigned char *)&" + memberValue + ";~n"
					result :+ indent + "    for (size_t j = 0; j < sizeof(" + memberValue + "); ++j) hash = (hash ^ bytes[j]) * 16777619u;~n"
					result :+ indent + "}~n"
				End If
				memberHash = "0"
			Else
				Local bits:String = "(uint64_t)" + memberValue
				If member.isPointer Then bits = "(uint64_t)(uintptr_t)" + memberValue
				memberHash = "((" + bits + ") ^ ((" + bits + ") >> 32))"
			End If
			result :+ indent + "hash = (hash ^ (uint32_t)(" + memberHash + ")) * 16777619u;~n"
			If member.staticLength Then result :+ "    }~n"
		Next
		Return result + "    return hash;~n}~n"
	End Function

	Function Implementation:String(structTag:String, members:TCompilerStructComparisonField[], ordering:Int, customMethod:String, embedded:Int, inequality:Int = False)
		Local result:String = Prototype(structTag, ordering, inequality) + " {~n"
		If customMethod.length Then
			If ordering Then Return result + "    return " + customMethod + "(&left, &right);~n}~n"
			Return result + "    return " + customMethod + "(&left, right);~n}~n"
		End If
		If inequality Then Return result + "    return !" + HelperName(structTag, False) + "(left, right);~n}~n"
		result :+ "    (void)left; (void)right;~n"
		For Local member:TCompilerStructComparisonField = EachIn members
			Local leftValue:String = "left." + member.cName
			Local rightValue:String = "right." + member.cName
			Local indent:String = "    "
			If member.staticLength Then
				result :+ "    for (size_t i = 0; i < " + member.staticLength + "; ++i) {~n"
				indent = "        "
				leftValue :+ "[i]"
				rightValue :+ "[i]"
			End If
			result :+ CompareField(member, leftValue, rightValue, ordering, embedded, indent)
			If member.staticLength Then result :+ "    }~n"
		Next
		If ordering Then Return result + "    return 0;~n}~n"
		Return result + "    return 1;~n}~n"
	End Function

	Function CompareField:String(member:TCompilerStructComparisonField, leftValue:String, rightValue:String, ordering:Int, embedded:Int, indent:String)
		Local callText:String
		If member.nestedStruct.length Then
			callText = HelperName(member.nestedStruct, ordering) + "(" + leftValue + ", " + rightValue + ")"
			If Not ordering Then Return indent + "if (!" + callText + ") return 0;~n"
		Else If member.isString Then
			Local compareName:String = "bbStringCompare"
			If embedded Then compareName = "bmx_embedded_string_compare"
			callText = compareName + "(" + leftValue + ", " + rightValue + ")"
		End If
		If Not ordering Then
			If callText.length Then Return indent + "if (" + callText + " != 0) return 0;~n"
			Return indent + "if (" + leftValue + " != " + rightValue + ") return 0;~n"
		End If
		If callText.length Then Return indent + "{ int cmp = " + callText + "; if (cmp) return cmp; }~n"
		If member.isObject And Not embedded Then
			leftValue = "((BBOBJECT)" + leftValue + ")"
			rightValue = "((BBOBJECT)" + rightValue + ")"
			Return indent + "if (" + leftValue + " != " + rightValue + ") {~n" + ..
				indent + "    if (!" + leftValue + " || " + leftValue + " == &bbNullObject) return -1;~n" + ..
				indent + "    if (!" + rightValue + " || " + rightValue + " == &bbNullObject) return 1;~n" + ..
				indent + "    int cmp = " + leftValue + "->clas->Compare(" + leftValue + ", " + rightValue + ");~n" + ..
				indent + "    if (cmp) return cmp;~n" + indent + "}~n"
		End If
		If member.isPointer Then
			leftValue = "((uintptr_t)" + leftValue + ")"
			rightValue = "((uintptr_t)" + rightValue + ")"
		End If
		Local result:String
		If member.isFloat Then
			' Keep NaNs in one equivalence class after finite values and infinities.
			result :+ indent + "if ((" + leftValue + " != " + leftValue + ") != (" + rightValue + " != " + rightValue + ")) return " + leftValue + " != " + leftValue + " ? 1 : -1;~n"
		End If
		result :+ indent + "if (" + leftValue + " < " + rightValue + ") return -1;~n"
		Return result + indent + "if (" + rightValue + " < " + leftValue + ") return 1;~n"
	End Function
End Type
