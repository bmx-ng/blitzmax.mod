SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleMemory

Function Check(ok:Int,reason:String)
	If Not ok Then Throw reason
End Function

Function Message:TSourceMessage(text:String,id:Int=1)
	Local item:TSourceMessage = New TSourceMessage
	item.id = id
	item.name = "save"
	item.text = text
	Return item
End Function

Local memory:TTranslationMemory = New TTranslationMemory("fr_CA")
Local src:TSourceMessage = Message("Save the current document")
Local dest:TSourceMessage = Message("Enregistrer le document")
memory.Update("files",src,dest)
Check(memory.Count()=1 And memory.Search(src)[0].score=100,"exact")
Check(Not memory.Search(src,PLURAL_OTHER,"files").Length,"skip self")
Local similar:TSourceMessage = Message("Save the current document as…")
Local hits:TTranslationMatch[] = memory.Search(similar)
Check(hits.Length=1 And hits[0].score<100 And hits[0].score>65,"fuzzy")
Local segments:TTranslationSegmentIndex=New TTranslationSegmentIndex
segments.Add(src.text,dest.text,"files",1,"save")
Local scored:TTranslationMatch[]=segments.Search(similar.text)
Check(scored.Length=1 And scored[0].score=hits[0].score,"fragment and full-message scores agree")
Local minimum:Int=scored[0].score
Check(Not segments.Search(similar.text,"",0,5,minimum+1).Length And segments.Search(similar.text,"",0,5,minimum).Length=1,"inclusive segment threshold")
Check(Not segments.Search(src.text,"files",1).Length,"exclude current message")
segments.Add(similar.text,dest.text,"new",2,"saveAs")
segments.Add(similar.text,"Sauvegarder","other",3,"other")
scored=segments.Search(similar.text)
Check(scored.Length=2 And scored[0].score=100 And scored[1].score=100,"deduplicate wording and keep best scores")
Print "Translation segment checks passed"

memory.Update("other",similar,Message("Enregistrer sous…"))
hits = memory.Search(similar)
Check(hits.Length=2 And hits[0].score=100 And hits[1].project="files","rank")
Check(memory.Search(similar,PLURAL_OTHER,"",1).Length=1,"limit")
Check(memory.Search(similar,PLURAL_OTHER,"",5,100).Length=1,"threshold")
Check(memory.Search(Message("Close")).Length=0,"unrelated")
memory.Update("third",similar,Message("Enregistrer sous…"))
Check(memory.Search(similar).Length=2,"deduplicate")
memory = TTranslationMemory.Decode(memory.Encode(),"third")
Check(memory.locale="fr-ca" And memory.Count()=2 And memory.Search(similar)[0].translation="Enregistrer sous…","round trip")
dest.translated=False
memory.Update("files",src,dest)
Check(memory.Count()=1 And memory.Search(src,PLURAL_OTHER,"",5,100).Length=0,"unconfirmed")
dest.translated=True
dest.sourceFingerprint = WordingFingerprint(src)
src.text :+ "!"
memory.Update("files",src,dest)
Check(memory.Count()=1,"stale")
dest.sourceFingerprint = ""
src.lifecycle="archived"
memory.Update("files",src,dest)
Check(memory.Count()=1,"archived")
Local param:TSourcePlaceholder = New TSourcePlaceholder
param.name="count"
param.kind="integer"
src = Message("")
dest = Message("")
For Local msg:TSourceMessage = EachIn [src,dest]
	msg.pluralArgument = "count"
	msg.placeholders = [param]
Next
src.forms[PLURAL_ONE]="One file"
src.forms[PLURAL_OTHER]="{count} files"
dest.forms[PLURAL_ONE]="Un fichier"
dest.forms[PLURAL_OTHER]="{count} fichiers"
dest.forms[PLURAL_FEW]="Quelques fichiers"
memory.Update("plural",src,dest)
dest.forms[PLURAL_ONE]="Modified"
memory = TTranslationMemory.Decode(memory.Encode())
Check(memory.Search(src,PLURAL_ONE)[0].translation="Un fichier","snapshot")
Check(memory.Search(src,PLURAL_OTHER)[0].translation="{count} fichiers","plural")
src.ordinal=True
Check(Not memory.Search(src,PLURAL_OTHER).Length,"cardinal suggestions excluded for ordinal messages")
src.ordinal=False
Check(memory.Search(src,PLURAL_FEW)[0].translation="Quelques fichiers","fallback source")
Check(Not memory.Search(src,PLURAL_ZERO).Length,"missing target")
Check(Not memory.Search(Message("One file")).Length,"singular")
param.kind="string"
Check(Not memory.Search(src,PLURAL_ONE).Length,"type mismatch")
param.kind="integer"
dest.forms[PLURAL_OTHER]="{wrong} fichiers"
memory.Update("plural",src,dest)
Check(memory.Count()=1,"invalid placeholders")
Local rejected:Int
Try
	TTranslationMemory.Decode("broken")
Catch problem:Object
	rejected=True
End Try
Check(rejected,"invalid file")
Local en:TMessageFile = New TMessageFile
en.locale = "en"
en.messages = [Message("Save all"),Message("Close",2)]
Local fr:TMessageFile = New TMessageFile
fr.locale = "fr-CA"
fr.messages = [Message("Tout enregistrer"),Message("Fermer",2)]
memory.IndexCatalogue("new",en,fr)
Check(memory.Count()=3 And memory.Search(en.messages[1])[0].translation="Fermer","catalogue")
fr.messages = fr.messages[..1]
memory.IndexCatalogue("new",en,fr)
Check(memory.Count()=2 And Not memory.Search(en.messages[1]).Length,"refresh project")
fr.locale = "fr"
rejected=False
Try
	memory.IndexCatalogue("new",en,fr)
Catch problem:Object
	rejected=True
End Try
Check(rejected And memory.Count()=2,"locale guard")
Print "Memory tests passed"

' Curation survives normal reindexing and the editor's skip-and-rebuild path.
Local managed:TTranslationMemory = New TTranslationMemory("fr")
src = Message("Open file")
dest = Message("Ouvrir")
managed.Update("a",src,dest)
managed.Update("b",src,dest)
Local pair:TTranslationMatch = managed.Entries()[0]
Check(pair.project="a" And pair.category=-1 And managed.Entries().Length=2,"browse without deduplication")
managed.EditTranslation(pair,"Ouvrir le fichier")
Check(dest.text="Ouvrir" And managed.Search(src,PLURAL_OTHER,"b")[0].translation="Ouvrir le fichier","memory only")
managed = TTranslationMemory.Decode(managed.Encode(),"a")
managed.Update("a",src,dest)
Check(managed.Entries()[0].translation="Ouvrir le fichier","reapply correction")
managed.RemoveEntry(managed.Entries()[0])
Check(Not managed.Encode().Contains("Ouvrir le fichier"),"remove text")
managed = TTranslationMemory.Decode(managed.Encode())
managed.Update("a",src,dest)
Check(managed.Count()=1 And managed.Entries()[0].project="b","do not resurrect")
dest.text="Ouvrir maintenant"
managed.Update("a",src,dest)
Check(managed.Count()=2 And managed.Entries()[0].translation=dest.text,"new revision")
For Local msg:TSourceMessage = EachIn [src,dest]
	msg.pluralArgument = "count"
	msg.placeholders = [param]
Next
src.forms[PLURAL_OTHER]="{count} files"
dest.forms[PLURAL_ONE]="Un fichier"
dest.forms[PLURAL_OTHER]="{count} fichiers"
managed.Update("a",src,dest)
Local forms:TTranslationMatch[] = managed.Entries()
Check(forms.Length=3 And forms[0].category=PLURAL_ONE And forms[0].source="{count} files","paired forms")
rejected=False
Try
	managed.EditTranslation(forms[1],"{wrong} choses")
Catch issue:Object
	rejected=True
End Try
Check(rejected And managed.Entries()[1].translation="{count} fichiers","atomic validation")
managed.EditTranslation(forms[0],"Un seul fichier")
managed = TTranslationMemory.Decode(managed.Encode())
Check(managed.Entries()[0].translation="Un seul fichier" And managed.Entries()[1].translation="{count} fichiers","edit one form")
managed.RemoveEntry(managed.Entries()[0])
Check(managed.Entries().Length=1,"remove whole message")
Print "Memory management checks passed"
