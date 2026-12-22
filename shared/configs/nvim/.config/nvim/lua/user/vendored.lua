-- True for third-party code: read, never edited. Those files get no
-- diagnostics, linting or format on save, and stay out of reference lists.
local dirs = { "/node_modules/", "/site-packages/", "/pkg/mod/" }

return function(path)
	for _, dir in ipairs(dirs) do
		if path:find(dir, 1, true) then return true end
	end
	return false
end
