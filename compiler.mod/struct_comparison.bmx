' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Type TCompilerStructComparisonField
	Field cName:String
	Field nestedStruct:String
	Field staticLength:Long
	Field isString:Int
	Field isFloat:Int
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
