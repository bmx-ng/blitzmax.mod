SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleSource

Function Check(ok:Int, reason:String)
	If Not ok Then Throw reason
End Function

If AppArgs.Length<>3 Then Throw "Pass the fixtures directory and a fresh output directory."
Local source:TMessageFile = TMessageFile.Load(AppArgs[1]+"/toolchain_language_en.bmxloc.toml")
Local target:TMessageFile = TMessageFile.Load(AppArgs[1]+"/toolchain_language_de.bmxloc.toml")
Local path:String = AppArgs[2]+"/sync.toml"
If FileType(path) Or FileType(path+".bmxcat") Then Throw "Choose a fresh output directory."
Local original:TSourceMessage = source.messages[0]
Local entry:TSourceMessage = target.messages[0]
Check(Not entry.sourceFingerprint,"legacy fixture")
Check(SyncTranslation(source,"de",target,path)=0,"legacy adoption")
target = TMessageFile.Load(path)
entry = target.messages[0]
Check(entry.sourceFingerprint=WordingFingerprint(original) And entry.translated,"baseline")
original.description = "A note for the translator"
Check(Not SourceWordingChanged(original,entry),"ignore guidance")
Local baseline:String = original.text
original.text = "雪🌍"
Check(WordingFingerprint(original)="v1:7883618253416624790","Unicode fingerprint")
CompileCatalogue(source,target,path+".bmxcat")
Check(Not TLocaleCatalogue.Load(path+".bmxcat").Contains(1),"exclude stale translations before sync")
Check(SyncTranslation(source,"de",target,path)=1,"detect change")
target = TMessageFile.Load(path)
entry = target.messages[0]
Check(entry.text="base override" And Not entry.translated And entry.translationState="review","retain previous wording")
Local first:String = LoadText(path)
Check(SyncTranslation(source,"de",target,path)=0 And LoadText(path)=first,"repeat sync")
Check(entry.previousWording.text=baseline And entry.sourceWording.text=original.text,"before and after snapshots")
original.text = "Third wording"
SyncTranslation(source,"de",target,path)
target = TMessageFile.Load(path)
entry = target.messages[0]
Check(entry.previousWording.text=baseline And entry.sourceWording.text=original.text,"retain initial comparison")
entry.translated = True
SyncTranslation(source,"de",target,path)
Check(Not TMessageFile.Load(path).messages[0].previousWording,"retire comparison on confirmation")
CompileCatalogue(source,target,path+".bmxcat")
Check(TLocaleCatalogue.Load(path+".bmxcat").Contains(1),"reconfirm")
original.text = "雪🌍"
SyncTranslation(source,"fr",Null,path)
target = TMessageFile.Load(path)
Check(target.messages[0].text=original.text,"UTF-8 skeleton")
original.text = "Different English"
SyncTranslation(source,"fr",target,path)
target = TMessageFile.Load(path)
Check(target.messages[0].text=original.text And Not target.messages[0].translated,"refresh skeleton")
target.messages[0].translationState = "draft"
original.text = "Another edit"
SyncTranslation(source,"fr",target,path)
target = TMessageFile.Load(path)
Check(target.messages[0].text="Different English" And target.messages[0].translationState="draft","preserve explicit source copy")
original.pluralArgument = "count"
original.forms[PLURAL_ONE] = "{count} item"
original.forms[PLURAL_OTHER] = "{count} items"
Check(WordingFingerprint(original)="v1:12308397868128112831","plural fingerprint")
original.forms[PLURAL_ONE] = "{count} item{"
original.forms[PLURAL_OTHER] = "count} items"
Check(WordingFingerprint(original)<>"v1:12308397868128112831","distinct form boundaries")
Print "Source fingerprint checks passed"
