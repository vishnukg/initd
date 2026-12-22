-- terraform-ls reads only init_options, never settings. Do not add .terraform or
-- .git to indexing.ignoreDirectoryNames: both are ignored already, and naming
-- them stops the server starting.
return {
	init_options = {
		terraform = {
			timeout = "30s",
		},
		validation = {
			enableEnhancedValidation = true,
		},
		experimentalFeatures = {
			validateOnSave = true,
			prefillRequiredFields = true,
		},
	},
}
