-- Bank Heist Mod: standalone Focus Mode keycard highlight add-on (VISE Luau script, GTA VI 1.0.2.1).
-- Free to use with public credit, see LICENSE.txt.
--
-- Mechanism:
--   Uses GTA VI's native Focus Mode ENTITYMASK pipeline:
--     GRAPHICS::_ADD_ENTITY_TO_ENTITY_MASK (0xEACAFCDC3907E032, "h,i32->")
--     GRAPHICS::_REMOVE_ENTITY_FROM_ENTITY_MASK (0x800ACB87A9587917, "h->")
--   Queries objects directly via OBJECT::GET_CLOSEST_OBJECT_OF_TYPE (0xB6C9BC961EBC05DD, isMission=false),
--   which avoids pool-backed container allocations and 400-object truncation in multi-floor interiors.
--   Edge-triggered on Focus enter/exit (PLAYER::IS_SPECIAL_ABILITY_ACTIVE slot 1), plus one silent
--   confirmation write 0.25s after entering Focus and low-frequency rescan while Focus is held.
--
-- Extensibility (no edits to bhm.luau / bhm_heist.luau required):
--   1. Edit scripts/lib/bhm_focus_cards.luau to declare model hashes and optional channels (0..5).
--   2. Emit vise.events at runtime:
--        "bhm_focus_register_model"    -> { hash = "0x...", label = "...", channel = 0..5? }
--        "bhm_focus_unregister_model"  -> { hash = "0x..." }
--        "bhm_focus_register_entity"   -> { entity = handle, label = "...", channel = 0..5? }
--        "bhm_focus_unregister_entity" -> { entity = handle }
--        "bhm_focus_set_channel"       -> { channel = 0..5 }

type ModelEntry = {
	hash: string,
	label: string,
	channel: number?,
}

type TrackedEntry = {
	label: string,
	ch: number,
}

type CustomEntityEntry = {
	label: string,
	channel: number?,
}

local PREFIX = "[bhm-focus] "
local FOCUS_POLL_INTERVAL = 0.05
local ACTIVE_SCAN_INTERVAL = 0.75
local REVERIFY_DELAY = 0.25
local ZERO_HASH = "0x0000000000000000"

local FALLBACK_DEFAULT_CHANNEL = 0
local FALLBACK_SCAN_RADIUS = 35.0
local FALLBACK_MODELS: { ModelEntry } = {
	{ hash = "0xC6F5D49ABAC8D1E3", label = "bhm_card_security" },
	{ hash = "0xECE5BC4843BE4724", label = "bhm_card_blank" },
	{ hash = "0x693944BBD0878746", label = "bhm_card_server" },
	{ hash = "0xEB1BF97ACEA774ED", label = "vanilla_keycard_1" },
	{ hash = "0xE5AAE86BEBF5BA66", label = "vanilla_keycard_2" },
	{ hash = "0x2921A1782E05A079", label = "vanilla_keycard_3" },
	{ hash = "0x4BA7699FDE475173", label = "vanilla_keycard_4" },
	{ hash = "0xF61024FF76764507", label = "vanilla_keycard_5" },
	{ hash = "0x553EF7A9DE71ED1B", label = "vanilla_id_card" },
	{ hash = "0x2BD6BCF9752BDF92", label = "vanilla_bank_card" },
}

type NativeDef = {
	h: string,
	sig: string,
	names: { string },
	fallback: string?,
}

local N: { [string]: NativeDef } = {
	PLAYER_PED_ID = { h = "", sig = "->h", names = { "PLAYER::PLAYER_PED_ID" } },
	GET_ENTITY_COORDS = { h = "", sig = "h,b->v3", names = { "ENTITY::GET_ENTITY_COORDS" } },
	ENTITY_EXISTS = { h = "", sig = "h->b", names = { "ENTITY::DOES_ENTITY_EXIST" } },
	CLOSEST_OBJ = { h = "", sig = "v3,f32,u64,u64,b->h", names = { "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" }, fallback = "0xB6C9BC961EBC05DD" },
	IS_SPECIAL_ABILITY_ACTIVE = { h = "", sig = "h,i32->b", names = { "PLAYER::IS_SPECIAL_ABILITY_ACTIVE" }, fallback = "0x82569A0F4E9DDC34" },
	ADD_ENTITY_MASK = { h = "", sig = "h,i32->", names = { "GRAPHICS::_ADD_ENTITY_TO_ENTITY_MASK", "GRAPHICS::ADD_ENTITY_TO_ENTITY_MASK" }, fallback = "0xEACAFCDC3907E032" },
	REMOVE_ENTITY_MASK = { h = "", sig = "h->", names = { "GRAPHICS::_REMOVE_ENTITY_FROM_ENTITY_MASK", "GRAPHICS::REMOVE_ENTITY_FROM_ENTITY_MASK" }, fallback = "0x800ACB87A9587917" },
}

local function log_(msg: string): ()
	vise.log(PREFIX .. msg)
end

local names_resolved = false
local function resolve_names(): ()
	if names_resolved then return end
	-- Pass 1: resolve all entries via official native names first (handles hash rotation across game updates)
	for _, entry in pairs(N) do
		if #entry.h <= 2 and #entry.names > 0 then
			for _, name in ipairs(entry.names) do
				local ok, h = pcall(vise.native.resolve, name)
				if ok and type(h) == "string" and #h > 2 then
					entry.h = h
					break
				end
			end
		end
	end
	-- Wait until VISE's native table is ready before falling back to 1.0.2.1 hashes
	if #N.PLAYER_PED_ID.h <= 2 then
		return
	end
	local all_ok = true
	for key, entry in pairs(N) do
		if #entry.h <= 2 then
			if entry.fallback and #entry.fallback > 2 then
				entry.h = entry.fallback
				if #entry.names > 0 then
					log_(string.format("native %s name lookup missed, using 1.0.2.1 fallback %s", key, entry.fallback))
				end
			else
				all_ok = false
			end
		end
	end
	names_resolved = all_ok
end

local err_once: { [string]: boolean } = {}
local function log_err_once(tag: string, msg: string): ()
	if err_once[tag] then return end
	err_once[tag] = true
	log_("ERR [" .. tag .. "] " .. msg)
end

local function nat(entry: NativeDef, ...): any
	if #entry.h <= 2 then return nil end
	local ok, a, b, c = pcall(vise.native.call, entry.h, entry.sig, ...)
	if not ok then
		log_err_once(entry.h, tostring(a))
		return nil
	end
	return a, b, c
end

local function nat_raw(entry: NativeDef, ...): (boolean, any)
	if #entry.h <= 2 then return false, "native unresolved" end
	local ok, a = pcall(vise.native.call, entry.h, entry.sig, ...)
	return ok, a
end

local function norm_hash(m: any): string?
	if m == nil then return nil end
	local s = tostring(m)
	if #s < 3 then return nil end
	local p2 = string.sub(s, 1, 2)
	if p2 ~= "0x" and p2 ~= "0X" then return nil end
	return "0x" .. string.upper(string.sub(s, 3))
end

local function valid_channel(ch: any): number?
	if type(ch) ~= "number" then return nil end
	if ch >= 0 and ch <= 5 and ch == math.floor(ch) then
		return ch
	end
	return nil
end

local function valid_ent(e: any): boolean
	if e == nil then return false end
	local okv, valid = pcall(vise.native.handle_valid, e)
	if not okv or valid ~= true then return false end
	return nat(N.ENTITY_EXISTS, e) == true
end

local function dist3(x1: number, y1: number, z1: number, x2: number, y2: number, z2: number): number
	local dx, dy, dz = x1 - x2, y1 - y2, z1 - z2
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- Registry state
local default_channel = FALLBACK_DEFAULT_CHANNEL
local scan_radius = FALLBACK_SCAN_RADIUS

local models_by_hash: { [string]: ModelEntry } = {}
local model_list: { ModelEntry } = {}
local custom_entities: { [any]: CustomEntityEntry } = {}

-- Runtime state
local focus_active = false
local focus_t = 0.0
local scan_t = 0.0
local reverify_t = -1.0

local tracked: { [any]: TrackedEntry } = {}
local masked: { [any]: { ch: number, label: string } } = {}

local function register_model(raw_hash: any, raw_label: any, raw_ch: any): boolean
	local h = norm_hash(raw_hash)
	if not h then return false end
	local label = (type(raw_label) == "string" and #raw_label > 0) and raw_label or h
	local ch = valid_channel(raw_ch)
	local existing = models_by_hash[h]
	if existing then
		existing.label = label
		existing.channel = ch
	else
		local entry: ModelEntry = { hash = h, label = label, channel = ch }
		models_by_hash[h] = entry
		model_list[#model_list + 1] = entry
	end
	return true
end

local function unregister_model(raw_hash: any): boolean
	local h = norm_hash(raw_hash)
	if not h or not models_by_hash[h] then return false end
	models_by_hash[h] = nil
	for i = #model_list, 1, -1 do
		if model_list[i].hash == h then
			table.remove(model_list, i)
		end
	end
	return true
end

local function load_registry(): ()
	local ok, reg = pcall(require, "bhm_focus_cards")
	if ok and type(reg) == "table" and type(reg.models) == "table" then
		local dc = valid_channel(reg.default_channel)
		if dc ~= nil then default_channel = dc end
		if type(reg.scan_radius) == "number" and reg.scan_radius > 0.0 then
			scan_radius = reg.scan_radius
		end
		for _, item in ipairs(reg.models) do
			if type(item) == "table" then
				register_model(item.hash, item.label, item.channel)
			end
		end
	else
		for _, item in ipairs(FALLBACK_MODELS) do
			register_model(item.hash, item.label, item.channel)
		end
	end
	log_(string.format("loaded (%d models, ch%d, radius %.0fm)", #model_list, default_channel, scan_radius))
end

local function apply_mask(e: any, ch: number, label: string, px: number?, py: number?, pz: number?, force_call: boolean?): ()
	if not valid_ent(e) then return end
	local prev = masked[e]
	if not force_call and prev and prev.ch == ch then
		return
	end
	local ok, err = nat_raw(N.ADD_ENTITY_MASK, e, ch)
	if not ok then
		log_err_once("mask_add_" .. tostring(ch), "ADD_ENTITY_MASK failed: " .. tostring(err))
		return
	end
	if prev == nil or prev.ch ~= ch then
		masked[e] = { ch = ch, label = label }
		local ex, ey, ez = nat(N.GET_ENTITY_COORDS, e, true)
		if type(ex) == "number" and type(ey) == "number" and type(ez) == "number"
			and type(px) == "number" and type(py) == "number" and type(pz) == "number" then
			log_(string.format("mask ON: %s -> ch%d at %.2f, %.2f, %.2f (dist %.1fm)",
				label, ch, ex, ey, ez, dist3(px, py, pz, ex, ey, ez)))
		else
			log_(string.format("mask ON: %s -> ch%d", label, ch))
		end
	end
end

local function remove_mask(e: any, label: string): ()
	if valid_ent(e) then
		local ok, err = nat_raw(N.REMOVE_ENTITY_MASK, e)
		if not ok then
			log_err_once("mask_remove", "REMOVE_ENTITY_MASK failed: " .. tostring(err))
		end
	end
	if masked[e] ~= nil then
		masked[e] = nil
		log_("mask OFF: " .. label)
	end
end

local function clear_all_masks(): ()
	local list: { { e: any, label: string } } = {}
	for e, rec in pairs(masked) do
		list[#list + 1] = { e = e, label = rec.label }
	end
	for _, it in ipairs(list) do
		remove_mask(it.e, it.label)
	end
end

local function scan_and_apply(x: number, y: number, z: number, force_reapply: boolean): number
	local found: { [any]: TrackedEntry } = {}
	for _, entry in ipairs(model_list) do
		local e = nat(N.CLOSEST_OBJ, x, y, z, scan_radius, entry.hash, ZERO_HASH, false)
		if valid_ent(e) then
			found[e] = { label = entry.label, ch = entry.channel or default_channel }
		end
	end

	local stale_custom: { any } = {}
	for e, rec in pairs(custom_entities) do
		if valid_ent(e) then
			found[e] = { label = rec.label, ch = rec.channel or default_channel }
		else
			stale_custom[#stale_custom + 1] = e
		end
	end
	for _, e in ipairs(stale_custom) do
		custom_entities[e] = nil
	end

	tracked = found

	local drop: { { e: any, label: string } } = {}
	for e, rec in pairs(masked) do
		if found[e] == nil then
			drop[#drop + 1] = { e = e, label = rec.label }
		end
	end
	for _, it in ipairs(drop) do
		remove_mask(it.e, it.label)
	end

	local count = 0
	for e, info in pairs(found) do
		count += 1
		apply_mask(e, info.ch, info.label, x, y, z, force_reapply)
	end
	return count
end

local function refresh_active_now(): ()
	if not focus_active then return end
	local ped = nat(N.PLAYER_PED_ID)
	if valid_ent(ped) then
		local x, y, z = nat(N.GET_ENTITY_COORDS, ped, true)
		if type(x) == "number" and type(y) == "number" and type(z) == "number" then
			scan_and_apply(x, y, z, true)
			return
		end
	end
	for e, info in pairs(tracked) do
		apply_mask(e, info.ch, info.label, nil, nil, nil, true)
	end
end

local function register_events(): ()
	local ev = (vise :: any).events
	if type(ev) ~= "table" or type(ev.on) ~= "function" then
		return
	end
	pcall(function()
		ev.on("bhm_focus_register_model", function(d: any)
			if type(d) ~= "table" then return end
			if register_model(d.hash, d.label, d.channel) and focus_active then
				refresh_active_now()
			end
		end)
		ev.on("bhm_focus_unregister_model", function(d: any)
			if type(d) ~= "table" then return end
			if unregister_model(d.hash) and focus_active then
				refresh_active_now()
			end
		end)
		ev.on("bhm_focus_register_entity", function(d: any)
			if type(d) ~= "table" or d.entity == nil then return end
			if not valid_ent(d.entity) then return end
			local label = (type(d.label) == "string" and #d.label > 0) and d.label or "custom_entity"
			local ch = valid_channel(d.channel)
			custom_entities[d.entity] = { label = label, channel = ch }
			if focus_active then
				local target_ch = ch or default_channel
				tracked[d.entity] = { label = label, ch = target_ch }
				apply_mask(d.entity, target_ch, label, nil, nil, nil, true)
			end
		end)
		ev.on("bhm_focus_unregister_entity", function(d: any)
			if type(d) ~= "table" or d.entity == nil then return end
			local rec = custom_entities[d.entity]
			custom_entities[d.entity] = nil
			tracked[d.entity] = nil
			if masked[d.entity] then
				remove_mask(d.entity, rec and rec.label or "custom_entity")
			end
		end)
		ev.on("bhm_focus_set_channel", function(d: any)
			if type(d) ~= "table" then return end
			local ch = valid_channel(d.channel)
			if ch == nil then return end
			default_channel = ch
			if focus_active then
				refresh_active_now()
			end
		end)
	end)
end

pcall(resolve_names)
load_registry()
register_events()

vise.on_tick(function(dt: number)
	resolve_names()

	focus_t -= dt
	if focus_t <= 0.0 then
		focus_t = FOCUS_POLL_INTERVAL
		local ped = nat(N.PLAYER_PED_ID)
		if not valid_ent(ped) then return end
		local ok1, v1 = nat_raw(N.IS_SPECIAL_ABILITY_ACTIVE, ped, 1)
		if not ok1 then
			log_err_once("sa_1", "IS_SPECIAL_ABILITY_ACTIVE slot1 failed: " .. tostring(v1))
		end
		local s1 = ok1 and v1 == true
		if s1 and not focus_active then
			focus_active = true
			local x, y, z = nat(N.GET_ENTITY_COORDS, ped, true)
			if type(x) == "number" and type(y) == "number" and type(z) == "number" then
				scan_and_apply(x, y, z, true)
			end
			scan_t = ACTIVE_SCAN_INTERVAL
			reverify_t = REVERIFY_DELAY
		elseif not s1 and focus_active then
			focus_active = false
			reverify_t = -1.0
			scan_t = 0.0
			clear_all_masks()
			tracked = {}
		end
	end

	if focus_active then
		if reverify_t > 0.0 then
			reverify_t -= dt
			if reverify_t <= 0.0 then
				reverify_t = -1.0
				for e, info in pairs(tracked) do
					if valid_ent(e) then
						nat_raw(N.ADD_ENTITY_MASK, e, info.ch)
					end
				end
			end
		end
		scan_t -= dt
		if scan_t <= 0.0 then
			scan_t = ACTIVE_SCAN_INTERVAL
			local ped = nat(N.PLAYER_PED_ID)
			if valid_ent(ped) then
				local x, y, z = nat(N.GET_ENTITY_COORDS, ped, true)
				if type(x) == "number" and type(y) == "number" and type(z) == "number" then
					scan_and_apply(x, y, z, false)
				end
			end
		end
	end
end)

if type(vise.on_unload) == "function" then
	vise.on_unload(function(reason: string)
		clear_all_masks()
		log_("unloaded (" .. tostring(reason) .. ")")
	end)
end
