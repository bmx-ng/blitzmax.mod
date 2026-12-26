SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleTMX

Function Check(ok:Int,label:String)
	If Not ok Then Throw label
End Function
Local memory:TTranslationMemory = New TTranslationMemory("de")
Local xml:String = "<?xml version='1.0'?><!DOCTYPE tmx SYSTEM 'tmx14.dtd'><tmx version='1.4'><header/><body><tu><tuv xml:lang='en-US'><seg>  Hello {name} &amp; 🌟</seg></tuv><tuv xml:lang='de-DE'><seg>Hallo {name} &amp; Grüße</seg></tuv></tu></body></tmx>"
Local plan:TTMXImport = TLocaleTMX.Prepare(memory,xml)
Check(plan.added=1 And Not memory.Count(),"detached import "+plan.added+" "+plan.invalid+" "+plan.unmatched+" "+plan.issue)
Local item:TTranslationMatch = plan.memory.Entries()[0]
Check(item.source="  Hello {name} & 🌟" And item.translation="Hallo {name} & Grüße","Unicode and whitespace "+item.source)
Print "TMX checks passed"
memory = plan.memory
Local unit:TTranslationUnit = New TTranslationUnit
unit.name = "count.items"
unit.signature = "count|count:integer|name:string"
unit.sources = ["","One item for {name}","","","","{count} items for {name}"]
unit.targets = ["","","","Wenige für {name}","","{count} Einträge~nfür {name}"]
memory.AppendUnit("/private/user/project/en/demo.toml",1,unit)
Local exported:String = TLocaleTMX.Encode(memory)
Check(Not exported.Contains("/private/") And exported.Contains("&amp;"),"metadata and entities")
Local again:TTMXImport = TLocaleTMX.Prepare(New TTranslationMemory("de"),exported)
Check(again.added=2 And Not again.invalid And again.memory.Entries().Length=3,"round trip "+again.issue+" "+again.added)
Local duplicate:TTMXImport = TLocaleTMX.Prepare(again.memory,exported)
Check(duplicate.duplicates=2 And Not duplicate.added,"ignore identical units")
Local found:Int
For Local u:TTranslationUnit = EachIn again.memory.Snapshots()
	If u.name<>unit.name Then Continue
	Check(u.signature=unit.signature And u.sources[1]=unit.sources[1] And Not u.sources[3] And u.targets[5]=unit.targets[5],"recover sparse plural")
	found=True
Next
Check(found,"find plural")
Local multi:String = "<tmx version='1.4'><header/><body><tu><tuv xml:lang='fr'><seg>FR</seg></tuv><tuv xml:lang='de'><seg>DE</seg></tuv><tuv xml:lang='en'><seg><![CDATA[A & B]]></seg></tuv></tu></body></tmx>"
plan = TLocaleTMX.Prepare(memory,multi)
Check(plan.added=1 And plan.memory.Count()=3,"multiple languages "+plan.unsupported+" "+plan.issue)
Local cdata:TTMXImport = TLocaleTMX.Prepare(New TTranslationMemory("de"),multi)
Check(cdata.memory.Entries()[0].source="A & B","CDATA content")
Check(TLocaleTMX.Prepare(New TTranslationMemory("it"),multi).unmatched=1,"unmatched locale")
Check(TLocaleTMX.Prepare(memory,multi.Replace("DE","<ph>id</ph>")).unsupported=1,"unsupported markup")
Check(TLocaleTMX.Prepare(memory,multi.Replace("DE","{unknown}")).invalid=1,"placeholder mismatch")
Check(TLocaleTMX.Prepare(plan.memory,multi.Replace("DE","DE2")).added=1,"different target")
Local bad:Int
Try
	TLocaleTMX.Prepare(memory,"<not-tmx/>")
Catch problem:Object
	bad=True
End Try
Check(bad And memory.Count()=2,"reject other XML without modifying memory")
Print "TMX exchange checks passed"
