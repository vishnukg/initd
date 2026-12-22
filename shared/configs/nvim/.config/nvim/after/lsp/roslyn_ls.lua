-- Open files only: "fullSolution", nvim-lspconfig's default, analyses every project in the
-- background. The cost is no diagnostics for files you have not opened.
return {
	settings = {
		["csharp|background_analysis"] = {
			dotnet_analyzer_diagnostics_scope = "openFiles",
			dotnet_compiler_diagnostics_scope = "openFiles",
		},
	},
}
