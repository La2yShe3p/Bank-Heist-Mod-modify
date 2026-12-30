-- Bank Heist Mod: declarative Focus Mode highlight registry for bhm_focus_highlight.luau, belongs in scripts/lib.
-- Free to use with public credit, see LICENSE.txt.
--
-- To highlight future cards or important props, append an entry to `models`:
--   { hash = "0xYOUR_MODEL_HASH_64", label = "friendly_name" }
-- Optional per-model channel override (`0..5`, overrides `default_channel`):
--   { hash = "0xYOUR_MODEL_HASH_64", label = "special_item", channel = 5 }
--
-- Verified GTA VI 1.0.2.1 EntityMask channels:
--   0 = light yellow highlight (vanilla important-item Focus color; default)
--   1 = blue overlay
--   2 = red overlay
--   3 = green overlay (cash / wallets)
--   4 = light yellow highlight (similar to channel 0)
--   5 = deep yellow overlay (stronger contrast under bright indoor lighting)

return {
	default_channel = 0,
	scan_radius = 35.0,
	models = {
		-- Bank Heist Mod custom card models (from SLOW.CARD_LOOKS in bhm_heist.luau)
		{ hash = "0xC6F5D49ABAC8D1E3", label = "bhm_card_security" },
		{ hash = "0xECE5BC4843BE4724", label = "bhm_card_blank" },
		{ hash = "0x693944BBD0878746", label = "bhm_card_server" },
		-- Vanilla fallback card models (from SLOW.CARD_LOOKS in bhm_heist.luau)
		{ hash = "0xEB1BF97ACEA774ED", label = "vanilla_keycard_1" },
		{ hash = "0xE5AAE86BEBF5BA66", label = "vanilla_keycard_2" },
		{ hash = "0x2921A1782E05A079", label = "vanilla_keycard_3" },
		{ hash = "0x4BA7699FDE475173", label = "vanilla_keycard_4" },
		{ hash = "0xF61024FF76764507", label = "vanilla_keycard_5" },
		{ hash = "0x553EF7A9DE71ED1B", label = "vanilla_id_card" },
		{ hash = "0x2BD6BCF9752BDF92", label = "vanilla_bank_card" },
	},
}
