-- No remote schemas: taplo 0.10.0 still trusts the compromised eMudhra root
-- certificates, so one could be tampered with. Turn back on with a release that
-- has webpki-roots 1.0.10 or newer (docs/nvim.md).
return {
	settings = {
		evenBetterToml = {
			schema = { enabled = false },
		},
	},
}
