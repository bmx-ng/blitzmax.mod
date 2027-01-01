' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import "generic_template_builder.bmx"
Import "generic_c_unit.bmx"

' Keep the specialization API available through a single source import.
' The template builder and C emitter share the specialization model and lowerer.
