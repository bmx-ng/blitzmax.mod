' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict

Rem
bbdoc: Finds a formatting profile, trying parent tags and then English.
returns: The selected record split into profile fields.
param: Requested language tag.
param: Sorted array of tag=index entries.
param: Pipe-delimited profile records indexed by the entries.
End Rem
Function LocaleProfile:String[](locale:String,languages:String[],records:String[])
	Local tag:String = locale.ToLower().Replace("_","-").Split(".")[0].Split("@")[0]
	Repeat
		Local lo:Int, hi:Int = languages.Length
		Local key:String = tag+"="
		' Records are sorted by tag, without the delimiter.
		While lo<hi
			Local mid:Int = (lo+hi)/2
			Local entry:String = languages[mid]
			If entry.StartsWith(key) Then Return records[Int(entry[key.Length..])].Split("|")
			If entry[..entry.Find("=")]<tag Then lo=mid+1 Else hi=mid
		Wend
		Local cut:Int = tag.FindLast("-")
		If cut<0 Then
			If tag="en" Then Throw "Missing default locale profile"
			tag="en"
		Else
			tag=tag[..cut]
		End If
	Forever
End Function
