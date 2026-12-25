' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict
Framework BRL.StandardIO
Import BRL.FileSystem
Import BlitzMax.Compiler
Import Crypto.SHA256Digest

Function Check(ok:Int, message:String)
	If Not ok Then Throw message
End Function

Function CheckOutputs(plan:TCompilerBuildOutputPlan, root:String, manifest:String, writes:Int)
	Local diagnostics:TCompilerDiagnostic[]
	Local result:TCompilerBuildMaterializationResult = TCompilerBuildOutputMaterializer.Materialize(plan, root, manifest, diagnostics)
	Check(diagnostics.Length = 0, "Could not publish Unicode build outputs")
	Check(result.writtenPaths.Length = writes, "Unexpected number of files written")
	Check(result.reusedPaths.Length = plan.files.Length + 1 - writes, "Unexpected number of files reused")
	For Local item:TCompilerBuildOutputFile = EachIn plan.files
		Local path:String = root + "/" + item.relativePath
		Check(FileType(path) = FILETYPE_FILE, "Missing output " + path)
		Check(LoadString(path, True) = item.content, "Incorrect UTF-8 content in " + path)
		Local digest:TSHA256 = New TSHA256
		Local input:TStream = ReadStream(path)
		Check(digest.Digest(input).ToLower() = item.contentDigest, "Manifest digest mismatch for " + path)
		input.Close()
	Next
	Check(LoadString(root + "/" + manifest, True) = plan.manifest, "Wrong manifest content")
End Function

Local root:String = AppDir + "/output-test-" + MilliSecs()
Check(Not FileType(root) And CreateDir(root), "Expected a fresh output directory")
Try
	Local plan:TCompilerBuildOutputPlan = New TCompilerBuildOutputPlan
	Local manifest:String = "новый 1.bmxbuild"
	Local source:String = "superstrict~n'@source ~q目录/проверка.bmx~q,1,0~n"
	plan.files :+ [TCompilerBuildOutputPlanner.CreateFile("application-c", "новый 1.c", "// проверка~n")]
	plan.files :+ [TCompilerBuildOutputPlanner.CreateFile("runtime-header", "目录/данные.h", "// 目录~n")]
	plan.files :+ [TCompilerBuildOutputPlanner.CreateFile("interface", "目录/🚀.i", source)]
	plan.manifest = TCompilerBuildOutputPlanner.Manifest(plan)
	CheckOutputs(plan, root, manifest, 4)
	CheckOutputs(plan, root, manifest, 0)

	' Force replacement of both generated content and the manifest.
	SaveString("stale", root + "/" + plan.files[1].relativePath)
	SaveString("stale", root + "/" + manifest)
	CheckOutputs(plan, root, manifest, 2)
	Check(LoadDir(root).Length = 3 And LoadDir(root + "/目录").Length = 2, "Unexpected files after publication")

	Check(CompilerLoadMaterializedText(root + "/目录/🚀.i") = source, "Unicode interface did not round-trip")
	Local legacy:String = "superstrict~n'" + Chr(239) + Chr(187) + Chr(191)
	SaveString(legacy, root + "/legacy.i")
	Check(CompilerLoadMaterializedText(root + "/legacy.i") = legacy, "Legacy interface bytes changed")

	' Also exercise both sides of the rename under a Unicode output root.
	CheckOutputs(plan, root + "/проект 1", manifest, 4)
Finally
	DeleteDir(root, True)
End Try
Print "Unicode build outputs passed"
