SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleQuality

Function Check(ok:Int,message:String)
	If Not ok Then Throw message
End Function

Local glossary:TLocaleGlossary = New TLocaleGlossary("fr")
glossary.Put("file","fichier")
glossary.Put("file browser","navigateur")
glossary.Put("MaxUI","MaxUI")
Local warnings:TLocaleWarning[] = TLocaleQuality.CheckText("Open file!","Ouvrir  fichiers",glossary)
Check(warnings.Length=3,"three issues")
Check(warnings[0].kind=ELocaleQuality.Terminology And warnings[0].message.Contains("fichier"),"whole term")
Check(warnings[1].kind=ELocaleQuality.Punctuation And warnings[2].kind=ELocaleQuality.Whitespace,"types")
Check(Not TLocaleQuality.CheckText("File browser!","Navigateur !",glossary).Length,"phrase and French spacing")
Check(Not TLocaleQuality.CheckText("File?","Fichier ?",glossary).Length,"case")
Check(Not TLocaleQuality.CheckText("File...","文件…").Length,"ellipsis")
Check(Not TLocaleQuality.CheckText("Ready?","جاهز؟").Length,"Arabic")
Check(Not TLocaleQuality.CheckText("Ready.","「完了。」").Length,"CJK")
Check(Not TLocaleQuality.CheckText("{file} 123","{file} 123",glossary).Length,"arguments only")
Check(Not TLocaleQuality.CheckText("MaxUI","MaxUI",glossary).Length,"approved name")
Check(TLocaleQuality.CheckText("Use MaxUI","use MaxUI",glossary)[0].kind=ELocaleQuality.Untranslated,"partial exception")
Check(TLocaleQuality.CheckText("Save {name}"," Save {name} ").Length=2,"untranslated and whitespace")
Check(TLocaleQuality.CheckText("Save~nAs","Enregistrer sous").Length=1,"newline")
Check(Not TLocaleQuality.CheckText("Save~r~nAs","Enregistrer~nsous").Length,"line endings")
Check(TLocaleQuality.CheckText("Save","Enregistrer~tici").Length=1,"tab")
Check(Not TLocaleQuality.CheckText("Save","").Length,"missing")
Local english:TSourceMessage = New TSourceMessage, target:TSourceMessage = New TSourceMessage
english.pluralArgument="count"
english.forms[PLURAL_OTHER]="{count} files!"
target.forms[PLURAL_FEW]="{count} fichiers"
warnings = TLocaleQuality.Check(english,target)
Check(warnings.Length=1 And warnings[0].category=PLURAL_FEW,"plural fallback")
english.lifecycle="archived"
Check(Not TLocaleQuality.Check(english,target).Length,"inactive")
Check(TLocaleQuality.CheckText("Save!","Save").Length=2,"punctuation alone is not translation")
Check(TLocaleQuality.CheckText("File {name}","{name} fichier",glossary).Length=0,"reordered argument")
Check(TLocaleQuality.CheckText("File {fichier}","{fichier} document",glossary).Length=1,"argument is not a term")
Check(TLocaleQuality.CheckText("  File","  Fichier",glossary).Length=0,"intentional spaces")
Check(TLocaleQuality.CheckText("File","Fichier ").Length=1,"trailing space")
Check(TLocaleQuality.CheckText("File and file","Document",glossary).Length=1,"deduplicate terminology")
Local rules:TLocaleQualityRules = New TLocaleQualityRules
rules.terminology = False
rules.whitespace = False
warnings = TLocaleQuality.CheckText("Open file!","Ouvrir  fichiers",glossary,PLURAL_OTHER,rules)
Check(warnings.Length=1 And warnings[0].kind=ELocaleQuality.Punctuation,"independent rules")
Check(Not TLocaleQuality.CheckText("MaxUI","MaxUI",glossary,PLURAL_OTHER,rules).Length,"approved name with terminology disabled")
rules.untranslated = False
rules.punctuation = False
Check(Not TLocaleQuality.CheckText("Open file!","Open  file",glossary,PLURAL_OTHER,rules).Length,"disable all")
english.lifecycle=""
Check(Not TLocaleQuality.Check(english,target,glossary,rules).Length,"plural settings")
warnings = TLocaleQuality.Check(english,target)
Local issue:TLocaleWarning = warnings[0]
Local key:String = issue.ExceptionKey(english,target)
target.forms[PLURAL_ONE]="another"
Check(key=issue.ExceptionKey(english,target),"unchanged form")
target.forms[PLURAL_FEW] :+ "?"
Check(key<>issue.ExceptionKey(english,target),"translation changed")
target.forms[PLURAL_FEW]="{count} fichiers"
english.forms[PLURAL_OTHER] :+ "!"
Check(key<>issue.ExceptionKey(english,target),"English fallback changed")
english.text="File"
english.pluralArgument=""
target.text="Document"
warnings = TLocaleQuality.Check(english,target,glossary)
key=warnings[0].ExceptionKey(english,target)
glossary.Put("file","dossier",glossary.Find("file"))
Check(key<>TLocaleQuality.Check(english,target,glossary)[0].ExceptionKey(english,target),"preferred translation changed")
Local position:TSourceMessage=New TSourceMessage
position.pluralArgument="n"
position.ordinal=True
position.forms[PLURAL_OTHER]="{n}th"
Local translated:TSourceMessage=New TSourceMessage
Local required:TLocalePluralRequirements=New TLocalePluralRequirements("en")
Check(Not required.Incomplete(position,translated),"unstarted translation")
translated.forms[PLURAL_OTHER]="{n}x"
translated.forms[PLURAL_ONE]="  "
warnings=TLocaleQuality.Check(position,translated,Null,Null,required)
Check(warnings.Length=3 And warnings[0].kind=ELocaleQuality.MissingPlural And warnings[1].category=PLURAL_TWO And warnings[2].category=PLURAL_FEW,"one warning per missing ordinal form")
position.ordinal=False
translated.forms[PLURAL_ONE]="{n}y"
Check(Not required.Incomplete(position,translated),"cardinal form coverage")
required=New TLocalePluralRequirements("fr")
Check(required.Incomplete(position,translated)=(1 Shl PLURAL_MANY),"French million")
rules.missingPlurals=False
Check(Not TLocaleQuality.Check(position,translated,Null,rules,required).Length,"disable missing form warnings")
position.lifecycle="archived"
Check(Not required.Incomplete(position,translated),"ignore archived plurals")
Print "Translation quality checks passed"
