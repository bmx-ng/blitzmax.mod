SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleGlossary
Function Check(ok:Int,reason:String)
	If Not ok Then Throw reason
End Function

Local glossary:TLocaleGlossary = New TLocaleGlossary("fr_CA")
glossary.Put("file","fichier")
glossary.Put("file browser","navigateur de fichiers")
glossary.Put("browser","navigateur")
glossary.Put("name","nom")
Local hits:TGlossaryMatch[] = glossary.Match("File Browser, files and FILE. {name} {{name}}")
Check(hits.Length=3,"phrase, word and escaped literal")
Check(hits[0].term.english="file browser" And hits[0].first=0 And hits[0].last=12,"longest phrase")
Check(hits[1].term.preferred="fichier" And hits[2].term.english="name","case and placeholders")
glossary = TLocaleGlossary.Decode(glossary.Encode())
Check(glossary.locale="fr-ca" And glossary.Entries().Length=4,"round trip")
Local failed:Int
Try
	glossary.Put(" FILE ","test")
Catch reason:Object
	failed=True
End Try
Check(failed And glossary.Find("file").preferred="fichier","duplicate")
glossary.Put("Folder","répertoire",glossary.Find("File"))
Check(glossary.Match("File folder")[0].term.preferred="répertoire","rename")
glossary.Remove(glossary.Find("Folder"))
Check(Not glossary.Match("folder").Length,"delete")
Print "Glossary checks passed"
