-- Shared layout rules for the JP modular station (grid, slot ids, helpers).
-- Grid: rows run along X (row 0 centred at X=0), segments run along Y (segment j centred at Y=j*40).
local vec3 = require "::/scripts/vec3.tl"
local transf = require "::/scripts/mat4.tl"

local layout = {}

layout.MOD_ID = "jpst_station"
layout.SEG_LEN = 40
layout.DEFAULT_WIDTH = 5
layout.TRACK_WIDTH = 5
layout.PLATFORM_HEIGHT = 1.1
layout.UNDERGROUND_Z = -7
layout.ELEVATED_Z = 10
layout.CONCOURSE_Z = 9 -- 2F concourse floor over ground tracks (and under 3F high viaducts)
layout.HIGH_ELEVATED_Z = 18 -- 3F elevated tracks/platforms (2x CONCOURSE_Z)
layout.CONCOURSE_HALF_WIDTH = 5
-- vanilla concrete deck without the game's piers; the station draws its own rigid-frame columns
layout.BRIDGE_TYPE = "jpst_station::/infrastructure/bridge/jpst_viaduct.bridge"

layout.KIND = { TRACK = 1, PLATFORM = 2, BUILDING = 3, CONCOURSE = 4, FORECOURT = 5, UNDER = 6, ROOF = 7, STAIRS = 8, DOORS = 9, SIGNS = 10 }
layout.LEVEL = { GROUND = 0, ELEVATED = 1, HIGH = 2 } -- 3..9 reserved (underground etc.)
layout.LEVEL_Z = { [0] = 0, [1] = layout.ELEVATED_Z, [2] = layout.HIGH_ELEVATED_Z }
layout.LEVEL_SUFFIX = { [0] = "", [1] = "_elevated", [2] = "_high" }
layout.SIDE = { MINUS_X = 0, PLUS_X = 1 }
layout.MAX_BUILDING_SEGS = 8 -- station buildings span 1..8 segments (40..320 m)
layout.DEFAULT_BUILDING_DEPTH = 17 -- used when a building module has no metadata.jpst_depth
-- Forecourt (駅前): a grid of 40 x 40 m cells behind the station buildings, FORECOURT_ROWS cells deep.
-- A forecourt module covers w (along the tracks) x h (away from the station) cells, 1..4 each.
layout.FORECOURT_CELL = 40
layout.FORECOURT_ROWS = 4
layout.MAX_FORECOURT_W = 4

layout.SLOT_TYPE = {
	[1] = "jpst_track",
	[2] = "jpst_platform",
	[3] = "jpst_building",
	[4] = "jpst_concourse",
	[5] = "jpst_forecourt",
	[6] = "jpst_underviaduct",
	[7] = "jpst_roof", -- platform roof (上家); same slot type on every level
	[8] = "jpst_stairs", -- platform stairs (階段); same slot type on every level
	[9] = "jpst_pdoors", -- platform screen doors (ホームドア); same slot type on every level
	[10] = "jpst_signs", -- hanging station-name / track-number signs (駅名標・番線表示); same slot type on every level
}

-- Track/platform slot types differ per level so the module picker only shows matching slots.
function layout.slotType(kind, level)
	if kind == layout.KIND.BUILDING or kind == layout.KIND.CONCOURSE or kind == layout.KIND.UNDER
		or kind == layout.KIND.ROOF or kind == layout.KIND.STAIRS or kind == layout.KIND.DOORS
		or kind == layout.KIND.SIGNS then
		return layout.SLOT_TYPE[kind]
	end
	return layout.SLOT_TYPE[kind] .. (layout.LEVEL_SUFFIX[level] or "")
end

-- Station buildings: the slot "row" packs side and length in segments (row = side + 2 * (size - 1)),
-- and every length has its own slot type: jpst_building (1 segment), jpst_building_2 .. jpst_building_8.
function layout.buildingRow(side, size)
	return side + 2 * ((size or 1) - 1)
end

function layout.buildingSideSize(row)
	return row % 2, math.floor(row / 2) + 1
end

function layout.buildingSlotType(size)
	if (size or 1) <= 1 then return layout.SLOT_TYPE[layout.KIND.BUILDING] end
	return layout.SLOT_TYPE[layout.KIND.BUILDING] .. "_" .. tostring(size)
end

-- Forecourt modules: row = side + 2 * d + 8 * ((w - 1) + 4 * (h - 1)), where d is the first cell row
-- counted from the station (0 = next to the buildings). Slot types: jpst_forecourt (1 x 1 cell) and
-- jpst_forecourt_<w>x<h> otherwise. `seg` is the first covered segment column (extends towards +Y).
function layout.forecourtRow(side, d, w, h)
	return side + 2 * d + 8 * ((w - 1) + 4 * (h - 1))
end

function layout.forecourtDecodeRow(row)
	local side = row % 2
	local r = math.floor(row / 2)
	local d = r % layout.FORECOURT_ROWS
	local code = math.floor(r / layout.FORECOURT_ROWS)
	return side, d, code % 4 + 1, math.floor(code / 4) + 1
end

function layout.forecourtSlotType(w, h)
	local base = layout.SLOT_TYPE[layout.KIND.FORECOURT]
	if w == 1 and h == 1 then return base end
	return base .. "_" .. tostring(w) .. "x" .. tostring(h)
end

-- Slot type for any slot id.
function layout.slotTypeOf(id)
	local kind, level, row = layout.decode(id)
	if kind == layout.KIND.BUILDING then
		local _, size = layout.buildingSideSize(row)
		return layout.buildingSlotType(size)
	elseif kind == layout.KIND.FORECOURT then
		local _, _, w, h = layout.forecourtDecodeRow(row)
		return layout.forecourtSlotType(w, h)
	end
	return layout.slotType(kind, level)
end

function layout.levelZ(level)
	return layout.LEVEL_Z[level] or 0
end

-- slot id = kind*10000000 + level*1000000 + (row+100)*1000 + (seg+100)
function layout.encode(kind, level, row, seg)
	return kind * 10000000 + level * 1000000 + (row + 100) * 1000 + (seg + 100)
end

function layout.decode(id)
	local kind = math.floor(id / 10000000)
	local rest = id - kind * 10000000
	local level = math.floor(rest / 1000000)
	rest = rest - level * 1000000
	local row = math.floor(rest / 1000) - 100
	local seg = rest % 1000 - 100
	return kind, level, row, seg
end

function layout.moduleName(file)
	return layout.MOD_ID .. "::/stations/jpst/" .. file .. ".module"
end

layout.TRACK_TYPES = { "simple", "standard", "high_speed" }

function layout.trackTemplate(typeName, catenary)
	return "::/infrastructure/track/" .. typeName .. "/" .. typeName .. (catenary and "_catenary" or "") .. ".street_template"
end

-- noPole: electrified track whose catenary poles are invisible (wires only); ignored without catenary
function layout.trackModuleFile(typeName, catenary, level, noPole)
	local infix = (level == layout.LEVEL.ELEVATED) and "elevated_"
		or (level == layout.LEVEL.HIGH) and "high_" or ""
	return "jpst_track_" .. infix .. typeName .. (catenary and "_catenary" or "") .. ((catenary and noPole) and "_nopole" or "")
end

function layout.trackModuleName(typeName, catenary, level, noPole)
	return layout.moduleName(layout.trackModuleFile(typeName, catenary, level, noPole))
end

-- Build the grid description from params.modules.
-- A row has a single level; if modules disagree the lowest slot id wins and the rest are ignored.
function layout.compute(modules)
	local L = {
		cells = {},      -- cells[row][seg] = { kind, level, id, module }
		rowLevel = {},   -- [row] = level
		widths = {},
		centres = {},
		buildings = {},  -- [slotId] = { module, side, size, seg, depth, front, back }
		buildingAt = { [0] = {}, [1] = {} }, -- buildingAt[side][seg] = slotId of the building covering it
		concourses = {}, -- [seg] = slotId (one per segment, explicit skin module)
		concourseActive = {}, -- [seg] = true when a 2F concourse is built (explicit module or triggered by stairs)
		concourseStairs = {}, -- [seg] = { [row] = true } platforms in seg with 2F-connecting stairs
		underViaducts = {}, -- [seg] = slotId of the 高架下駅舎 (one per segment, needs an elevated row)
		roofCover = {},  -- roofCover[row][seg] = true when that roof spans the neighbouring tracks (metadata.jpst_roof_cover)
		roofs = {},      -- roofs[row][seg] = slotId of the platform roof (needs a platform on the same level)
		signs = {},      -- signs[row][seg] = slotId of the platform signs (needs a platform on the same level)
		signZ = {},      -- signZ[row][seg] = hanging height under the roof there (roof metadata.jpst_sign_z), nil = no sign can hang
		doors = {},      -- doors[row][seg] = slotId of the platform screen doors (needs a platform on the same level)
		stairs = {},     -- stairs[row][seg] = slotId of the platform stairs (needs a platform on the same level)
		stairsDir = {},  -- stairsDir[row][seg] = "down" | "up"
		forecourts = {}, -- [slotId] = { module, level, side, d, w, h, seg }
		forecourtAt = { [0] = {}, [1] = {} }, -- forecourtAt[side][d][seg] = slotId (1F)
		forecourtBase = {}, -- [side] = X where forecourt row 0 starts (outermost building back), nil = no building
		ignored = {},    -- [slotId] = true: module kept in its slot but not built (level conflict, orphan building)
		segs = {},       -- [seg] = { minRow, maxRow }
		minRow = 0, maxRow = 0, minSeg = 0, maxSeg = 0,
		empty = true,
	}
	local ids = {}
	for id in pairs(modules or {}) do ids[#ids + 1] = id end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local m = modules[id]
		local kind, level, row, seg = layout.decode(id)
		local cellKind = (kind == layout.KIND.TRACK or kind == layout.KIND.PLATFORM)
		local fits = cellKind and layout.LEVEL_Z[level] ~= nil
			and (L.rowLevel[row] == nil or L.rowLevel[row] == level)
			and not (L.cells[row] and L.cells[row][seg])
		if fits then
			L.rowLevel[row] = level
			L.cells[row] = L.cells[row] or {}
			L.cells[row][seg] = { kind = kind, level = level, id = id, module = m }
			local w = (m.metadata and m.metadata.jpst_width) or layout.DEFAULT_WIDTH
			L.widths[row] = math.max(L.widths[row] or 0, w)
			if L.empty then
				L.minRow, L.maxRow, L.minSeg, L.maxSeg = row, row, seg, seg
				L.empty = false
			else
				L.minRow = math.min(L.minRow, row)
				L.maxRow = math.max(L.maxRow, row)
				L.minSeg = math.min(L.minSeg, seg)
				L.maxSeg = math.max(L.maxSeg, seg)
			end
			local s = L.segs[seg]
			if s then
				s.minRow = math.min(s.minRow, row)
				s.maxRow = math.max(s.maxRow, row)
			else
				L.segs[seg] = { minRow = row, maxRow = row }
			end
		elseif kind == layout.KIND.BUILDING then
			L.buildings[id] = { module = m }
		elseif kind == layout.KIND.FORECOURT and level == layout.LEVEL.GROUND then
			L.forecourts[id] = { module = m, level = level }
		elseif kind == layout.KIND.CONCOURSE and L.concourses[seg] == nil then
			L.concourses[seg] = id
		elseif kind == layout.KIND.UNDER and level == layout.LEVEL.GROUND and L.underViaducts[seg] == nil then
			L.underViaducts[seg] = id
		elseif kind == layout.KIND.ROOF then
			-- ids sort by kind, so every platform cell is known here
			local c = L.cells[row] and L.cells[row][seg]
			if c and c.kind == layout.KIND.PLATFORM and c.level == level then
				L.roofs[row] = L.roofs[row] or {}
				L.roofs[row][seg] = id
				if m.metadata and m.metadata.jpst_sign_z then
					L.signZ[row] = L.signZ[row] or {}
					L.signZ[row][seg] = m.metadata.jpst_sign_z
				end
				if m.metadata and m.metadata.jpst_roof_cover then
					L.roofCover[row] = L.roofCover[row] or {}
					L.roofCover[row][seg] = true
				end
			else
				L.ignored[id] = true
			end
		elseif kind == layout.KIND.STAIRS then
			local c = L.cells[row] and L.cells[row][seg]
			local dir = (m and m.metadata and m.metadata.jpst_stairs_dir) or "down"
			-- "up" stairs only make sense on 1F ground platforms (to 2F concourse)
			if c and c.kind == layout.KIND.PLATFORM and c.level == level
				and (dir == "down" or level == layout.LEVEL.GROUND) then
				L.stairs[row] = L.stairs[row] or {}
				L.stairs[row][seg] = id
				L.stairsDir[row] = L.stairsDir[row] or {}
				L.stairsDir[row][seg] = dir
			else
				L.ignored[id] = true
			end
		elseif kind == layout.KIND.SIGNS then
			local c = L.cells[row] and L.cells[row][seg]
			if c and c.kind == layout.KIND.PLATFORM and c.level == level then
				L.signs[row] = L.signs[row] or {}
				L.signs[row][seg] = id
			else
				L.ignored[id] = true
			end
		elseif kind == layout.KIND.DOORS then
			local c = L.cells[row] and L.cells[row][seg]
			if c and c.kind == layout.KIND.PLATFORM and c.level == level then
				L.doors[row] = L.doors[row] or {}
				L.doors[row][seg] = id
			else
				L.ignored[id] = true
			end
		else
			L.ignored[id] = true
		end
	end
	-- A building needs rows in every segment it covers and must not overlap another building on its side
	-- (lowest slot id wins).
	local bids = {}
	for id in pairs(L.buildings) do bids[#bids + 1] = id end
	table.sort(bids)
	for _, id in ipairs(bids) do
		local _, _, row, seg = layout.decode(id)
		local side, size = layout.buildingSideSize(row)
		local ok = size <= layout.MAX_BUILDING_SEGS and side <= layout.SIDE.PLUS_X
		for s = seg, seg + size - 1 do
			if not ok then break end
			if not L.segs[s] or L.buildingAt[side][s] then ok = false end
		end
		if ok then
			local b = L.buildings[id]
			b.side, b.size, b.seg = side, size, seg
			b.depth = (b.module and b.module.metadata and b.module.metadata.jpst_depth) or layout.DEFAULT_BUILDING_DEPTH
			for s = seg, seg + size - 1 do L.buildingAt[side][s] = id end
		else
			L.buildings[id] = nil
			L.ignored[id] = true
		end
	end

	-- A 2F concourse (z = 9 m) clears 1F ground rows and passes under 3F high viaducts (z = 18 m),
	-- but would cut through a 2F elevated viaduct (z = 10 m).
	for seg, id in pairs(L.concourses) do
		if layout.canHaveConcourse(L, seg) then
			L.concourseActive[seg] = true
		else
			L.concourses[seg] = nil
			L.ignored[id] = true
		end
	end
	-- Stairs-driven 2F concourse: 1F "up" stairs and 3F "down" stairs trigger a 2F concourse in their segment.
	for row, segs in pairs(L.stairs) do
		for seg, id in pairs(segs) do
			local c = L.cells[row] and L.cells[row][seg]
			local dir = L.stairsDir[row] and L.stairsDir[row][seg] or "down"
			if c and c.level == layout.LEVEL.GROUND and dir == "up" then
				if layout.canHaveConcourse(L, seg) then
					L.concourseActive[seg] = true
					L.concourseStairs[seg] = L.concourseStairs[seg] or {}
					L.concourseStairs[seg][row] = true
				else
					L.stairs[row][seg] = nil
					L.stairsDir[row][seg] = nil
					L.ignored[id] = true
				end
			elseif c and c.level == layout.LEVEL.HIGH and dir == "down" and layout.canHaveConcourse(L, seg) then
				L.concourseActive[seg] = true
				L.concourseStairs[seg] = L.concourseStairs[seg] or {}
				L.concourseStairs[seg][row] = true
			end
		end
	end

	-- The station building under the viaduct needs at least one elevated row in its segment.
	for seg, id in pairs(L.underViaducts) do
		if not layout.elevatedBlocks(L, seg)[1] then
			L.underViaducts[seg] = nil
			L.ignored[id] = true
		end
	end

	local lo = math.min(L.minRow, 0) - 1
	local hi = math.max(L.maxRow, 0) + 1
	for r = lo, hi do
		L.widths[r] = L.widths[r] or layout.DEFAULT_WIDTH
	end
	L.centres[0] = 0
	for r = 1, hi do
		L.centres[r] = L.centres[r - 1] + L.widths[r - 1] / 2 + L.widths[r] / 2
	end
	for r = -1, lo, -1 do
		L.centres[r] = L.centres[r + 1] - L.widths[r + 1] / 2 - L.widths[r] / 2
	end
	for _, b in pairs(L.buildings) do
		b.front = layout.buildingFront(L, b.side, b.seg, b.size)
		local dir = (b.side == layout.SIDE.MINUS_X) and -1 or 1
		b.back = b.front + dir * b.depth
		local base = L.forecourtBase[b.side]
		if base == nil or (dir < 0 and b.back < base) or (dir > 0 and b.back > base) then
			L.forecourtBase[b.side] = b.back
		end
	end
	-- A forecourt module needs a building on its side in every column it covers and must stay inside
	-- the forecourt grid without overlapping another forecourt module (lowest slot id wins).
	for side = 0, 1 do
		for d = 0, layout.FORECOURT_ROWS - 1 do L.forecourtAt[side][d] = {} end
	end
	local fids = {}
	for id in pairs(L.forecourts) do fids[#fids + 1] = id end
	table.sort(fids)
	local function accept(id, side, d, w, h, seg)
		local f = L.forecourts[id]
		f.side, f.d, f.w, f.h, f.seg = side, d, w, h, seg
		for dd = d, d + h - 1 do
			for s = seg, seg + w - 1 do L.forecourtAt[side][dd][s] = id end
		end
	end
	-- Bus bays may also continue past the buildings: next to a building column or another bay (chained,
	-- so they are retried until nothing new fits).
	local pending = {}
	for _, id in ipairs(fids) do
		local _, _, row, seg = layout.decode(id)
		local side, d, w, h = layout.forecourtDecodeRow(row)
		if layout.forecourtFits(L, side, d, w, h, seg) then
			accept(id, side, d, w, h, seg)
		elseif layout.isBayModule(L.forecourts[id].module) then
			pending[#pending + 1] = id
		else
			L.forecourts[id] = nil
			L.ignored[id] = true
		end
	end
	local progress = true
	while progress and #pending > 0 do
		progress = false
		local rest = {}
		for _, id in ipairs(pending) do
			local _, _, row, seg = layout.decode(id)
			local side, d, w, h = layout.forecourtDecodeRow(row)
			if layout.forecourtFits(L, side, d, w, h, seg, nil, true) then
				accept(id, side, d, w, h, seg)
				progress = true
			else
				rest[#rest + 1] = id
			end
		end
		pending = rest
	end
	for _, id in ipairs(pending) do
		L.forecourts[id] = nil
		L.ignored[id] = true
	end
	return L
end

function layout.isBayModule(m)
	return type(m) == "table" and m.metadata ~= nil and m.metadata.jpst_bus_bay == true
end

-- Column that a bus bay may continue from: a building column or a column held by a placed bay.
local function bayAnchor(L, side, s, selfId)
	if L.buildingAt[side][s] then return true end
	local occ = L.forecourtAt[side][0] and L.forecourtAt[side][0][s]
	return occ ~= nil and occ ~= selfId and L.forecourts[occ] ~= nil and layout.isBayModule(L.forecourts[occ].module)
end

-- Whether a forecourt module of w x h cells at (side, d, seg) fits: inside the grid, a building on that
-- side (to set the forecourt base line), every covered column within the station's segments, and no other
-- forecourt module (other than `selfId`) in the covered cells.
-- `ext`: bus bay in the first cell row continuing past the station's segments next to a building or bay.
function layout.forecourtFits(L, side, d, w, h, seg, selfId, ext)
	if side > layout.SIDE.PLUS_X or w < 1 or w > layout.MAX_FORECOURT_W or h < 1 or d < 0
		or d + h > layout.FORECOURT_ROWS or not L.forecourtBase[side] then
		return false
	end
	if ext and (d ~= 0 or h ~= 1) then return false end
	local anchored = false
	for s = seg, seg + w - 1 do
		if L.segs[s] then anchored = true
		elseif not ext then return false end
		for dd = d, d + h - 1 do
			local occ = L.forecourtAt[side][dd] and L.forecourtAt[side][dd][s]
			if occ and occ ~= selfId then return false end
		end
	end
	if ext and not anchored then
		anchored = bayAnchor(L, side, seg - 1, selfId) or bayAnchor(L, side, seg + w, selfId)
	end
	return not ext or anchored
end

function layout.get(L, row, seg)
	return L.cells[row] and L.cells[row][seg]
end

function layout.isTrack(L, row, seg)
	local c = layout.get(L, row, seg)
	return c ~= nil and c.kind == layout.KIND.TRACK
end

function layout.isPlatform(L, row, seg)
	local c = layout.get(L, row, seg)
	return c ~= nil and c.kind == layout.KIND.PLATFORM
end

function layout.hasStairs(L, row, seg)
	return L.stairs[row] ~= nil and L.stairs[row][seg] ~= nil
end

function layout.stairsDir(L, row, seg)
	return L.stairsDir[row] and L.stairsDir[row][seg] or nil
end

-- Whether a 2F concourse (z = 9 m) can span segment `seg`: needs at least one row and no 2F elevated (10 m) row.
function layout.canHaveConcourse(L, seg)
	local s = L.segs[seg]
	if not s then return false end
	for row = s.minRow, s.maxRow do
		local c = L.cells[row] and L.cells[row][seg]
		if c and c.level == layout.LEVEL.ELEVATED then return false end
	end
	return true
end

-- Whether the platform at (row, seg) should cut the floor stairwell down to B1F (1F) or 1F (2F elevated,
-- or 3F high when no 2F concourse is active in seg).
function layout.hasDownStairs(L, row, seg)
	if not layout.hasStairs(L, row, seg) then return false end
	if layout.stairsDir(L, row, seg) == "up" then return false end
	local c = layout.get(L, row, seg)
	if c and c.level == layout.LEVEL.HIGH and L.concourseActive[seg] then return false end
	return true
end

-- Platforms in `seg` that connect to its 2F concourse: if any platform in `seg` has 2F-connecting stairs
-- (1F "up" or 3F "down"), connect those; otherwise (explicit concourse module with no 2F stairs), connect all.
function layout.concoursePlatforms(L, seg)
	local s = L.segs[seg]
	if not s then return {} end
	local cs = L.concourseStairs[seg]
	local hasExplicit = cs ~= nil and next(cs) ~= nil
	local out = {}
	for row = s.minRow, s.maxRow do
		local c = layout.get(L, row, seg)
		if c and c.kind == layout.KIND.PLATFORM and c.level ~= layout.LEVEL.ELEVATED then
			if not hasExplicit or cs[row] then
				table.insert(out, { row = row, cell = c })
			end
		end
	end
	return out
end

function layout.hasRoof(L, row, seg)
	return L.roofs[row] ~= nil and L.roofs[row][seg] ~= nil
end

function layout.width(L, row)
	return L.widths[row] or layout.DEFAULT_WIDTH
end

function layout.centre(L, row)
	return L.centres[row] or 0
end

function layout.segY(seg)
	return seg * layout.SEG_LEN
end

function layout.rowLevel(L, row)
	return L.rowLevel[row]
end

function layout.isElevatedLevel(level)
	return level ~= nil and level > layout.LEVEL.GROUND
end

function layout.isElevated(L, row)
	return layout.isElevatedLevel(L.rowLevel[row])
end

-- Cell frame stays at ground level (z=0) for every level; modules add their own height.
function layout.cellTransf(L, row, seg)
	return transf.transl(vec3.new(layout.centre(L, row), layout.segY(seg), 0))
end

-- Slot marker position: raised for elevated slots so they are clickable above the ground ones.
function layout.slotTransf(L, row, seg, level)
	return transf.transl(vec3.new(layout.centre(L, row), layout.segY(seg), layout.levelZ(level)))
end

-- Outer X edges of the rows used in a segment.
function layout.segEdges(L, seg)
	local s = L.segs[seg]
	if not s then return nil end
	return layout.centre(L, s.minRow) - layout.width(L, s.minRow) / 2,
		layout.centre(L, s.maxRow) + layout.width(L, s.maxRow) / 2
end

-- X of a building front: the outermost row edge over every segment it covers.
function layout.buildingFront(L, side, seg, size)
	local front
	for s = seg, seg + (size or 1) - 1 do
		local xL, xR = layout.segEdges(L, s)
		if xL then
			if side == layout.SIDE.MINUS_X then
				front = front and math.min(front, xL) or xL
			else
				front = front and math.max(front, xR) or xR
			end
		end
	end
	return front
end

-- Building frame: origin at the middle of the front, local +X along the tracks, local -Y away from them.
-- A building of `size` segments starts at segment `seg` and extends towards +Y.
function layout.buildingTransf(L, side, seg, size)
	size = size or 1
	local x = layout.buildingFront(L, side, seg, size)
	if not x then return nil end
	local y = layout.segY(seg) + (size - 1) * layout.SEG_LEN / 2
	if side == layout.SIDE.MINUS_X then
		return transf.rotZTransl(math.rad(-90), vec3.new(x, y, 0))
	end
	return transf.rotZTransl(math.rad(90), vec3.new(x, y, 0))
end

-- Local X (building frame) of the centre of segment `s` for a building anchored at `seg`.
function layout.buildingLocalX(side, seg, size, s)
	local dy = (s - seg) * layout.SEG_LEN - ((size or 1) - 1) * layout.SEG_LEN / 2
	return side == layout.SIDE.MINUS_X and -dy or dy
end

-- Forecourt frame: origin at the centre of the covered cells, local +X along the tracks, local +Y towards
-- the station (same orientation as the building frame). Cell row d starts FORECOURT_CELL * d outside the
-- forecourt base line.
function layout.forecourtTransf(L, side, seg, d, w, h)
	local base = L.forecourtBase[side]
	if not base then return nil end
	local C = layout.FORECOURT_CELL
	local dir = (side == layout.SIDE.MINUS_X) and -1 or 1
	local x = base + dir * (d * C + h * C / 2)
	local y = layout.segY(seg) + (w - 1) * layout.SEG_LEN / 2
	return transf.rotZTransl(math.rad(side == layout.SIDE.MINUS_X and -90 or 90), vec3.new(x, y, 0))
end

-- Local X (forecourt frame) of the centre of segment column `s` for a module anchored at `seg`, w wide.
-- The frame is rotated like the building frame, so on the -X side local +X runs towards -Y.
function layout.forecourtColumnX(side, seg, w, s)
	return layout.buildingLocalX(side, seg, w, s)
end

-- Distance from the forecourt base line to the back of the building in column `s` (0 for the deepest).
function layout.forecourtGap(L, side, s)
	local bid = L.buildingAt[side][s]
	local b = bid and L.buildings[bid]
	if not b or not L.forecourtBase[side] then return 0 end
	return math.abs(L.forecourtBase[side] - b.back)
end

-- Runs of adjacent elevated rows of the same level in a segment:
-- { { first = row, last = row, level = level }, ... } from -X to +X.
function layout.elevatedBlocks(L, seg)
	local blocks = {}
	local s = L.segs[seg]
	if not s then return blocks end
	local cur
	for row = s.minRow, s.maxRow do
		local c = L.cells[row] and L.cells[row][seg]
		if c and layout.isElevatedLevel(c.level) then
			if cur and cur.last == row - 1 and cur.level == c.level then
				cur.last = row
			else
				cur = { first = row, last = row, level = c.level }
				table.insert(blocks, cur)
			end
		end
	end
	return blocks
end

-- Column lines of the viaduct (ラーメン高架橋) under an elevated block, in station X: both outer edges
-- (inset) and inner row boundaries at least minGap from the previous line and the far edge.
-- Shared by the viaduct frames of the elevated cells and the columns of the 高架下駅舎.
layout.VIADUCT_FRAME_YS = { -15, -5, 5, 15 }
function layout.viaductColumnXs(L, b, inset, minGap)
	local x0 = layout.centre(L, b.first) - layout.width(L, b.first) / 2
	local x1 = layout.centre(L, b.last) + layout.width(L, b.last) / 2
	local xs = { x0 + inset }
	local last = xs[1]
	for row = b.first, b.last - 1 do
		local xb = layout.centre(L, row) + layout.width(L, row) / 2
		if xb - last >= minGap and x1 - xb >= minGap then
			table.insert(xs, xb)
			last = xb
		end
	end
	table.insert(xs, x1 - inset)
	return xs, x0, x1
end

-- Slot of the 高架下駅舎: ground level, centred under all elevated rows of the segment.
function layout.underViaductSlotTransf(L, seg)
	local blocks = layout.elevatedBlocks(L, seg)
	if not blocks[1] then return nil end
	local a, b = blocks[1].first, blocks[#blocks].last
	local x0 = layout.centre(L, a) - layout.width(L, a) / 2
	local x1 = layout.centre(L, b) + layout.width(L, b) / 2
	return transf.transl(vec3.new((x0 + x1) / 2, layout.segY(seg), 0)), (x1 - x0) / 2
end

function layout.concourseSlotTransf(L, seg)
	local xL, xR = layout.segEdges(L, seg)
	return transf.transl(vec3.new((xL + xR) / 2, layout.segY(seg), layout.CONCOURSE_Z))
end

-- Bus rotary (バスロータリー / 大規模バスプール): a 1F forecourt module; geometry in the forecourt frame
-- (+Y towards the station). Buses run counter-clockwise (right-hand traffic: enter at +2.5, stops heading -X
-- so right-hand doors face the +Y sidewalk, leave at -2.5).
-- h == 1: single boarding row along the station side (with an island-side bypass lane when w >= 2).
-- h >= 2: multi-island bus pool (station-side row + central boarding island, 4+ independent stops).
layout.ROTARY = {
	SIDEWALK = 8,    -- sidewalk / island depth
	STOP = 10,       -- bus stop lane offset from row top edge
	PASS = 13.5,     -- bypass (overtaking) lane offset from row top edge
	WALK = 6.5,      -- sidewalk pedestrian lane offset from row top edge
	ENTRY = 8,       -- street stub length inside the outer edge
	STUB_EXT = 12,   -- street stub extension outside -hy (total 20 m, clears 4-6 lane arterial crossings)
	TURN = 12,       -- stop straight ends at +-(hx - TURN)
	TAPER = 4,       -- lane-change taper into/out of each stop pocket
}

function layout.rotaryGeometry(w, h, entrySide)
	local R = layout.ROTARY
	local C = layout.FORECOURT_CELL
	local hx, hy = w * C / 2, h * C / 2
	local g = { hx = hx, hy = hy, w = w, h = h }
	g.entryY = -hy + R.ENTRY
	g.stopX = hx - R.TURN
	g.taper = R.TAPER
	if entrySide == "left" and w >= 2 then
		g.entryX = -(hx - 12)
	elseif entrySide == "right" and w >= 2 then
		g.entryX = hx - 12
	else
		g.entryX = 0
	end

	local function makeStops()
		local stops = {}
		for i = w - 1, 0, -1 do
			local x1 = math.min(-hx + (i + 1) * C, g.stopX)
			local x0 = math.max(-hx + i * C, -g.stopX)
			if x1 - x0 > 1 then stops[#stops + 1] = { x1, x0 } end
		end
		return stops
	end

	-- Boarding rows from station side (+Y) downward
	local rowTops = { hy }
	if h >= 2 then rowTops[#rowTops + 1] = hy - 20 end -- central boarding island (y = +12..+20 for 2x2)
	g.rows = {}
	for idx, topY in ipairs(rowTops) do
		local stops = makeStops()
		local useBypass = (#stops >= 2)
		g.rows[#g.rows + 1] = {
			topY = topY,
			kerbY = topY - R.SIDEWALK,
			stopY = topY - R.STOP,
			passY = topY - R.PASS,
			walkY = topY - R.WALK,
			isIsland = idx > 1,
			stops = stops,
			useBypass = useBypass,
			laneY = useBypass and (topY - R.PASS) or (topY - R.STOP),
		}
	end

	-- Convenience aliases for the primary (station-side) row
	local r1 = g.rows[1]
	local rLast = g.rows[#g.rows]
	g.kerbY, g.stopY, g.walkY, g.stops = r1.kerbY, r1.stopY, r1.walkY, r1.stops

	if #g.rows >= 2 then g.distX = hx - 6 end
	local endX = (#g.rows == 1) and g.stopX or g.distX
	local sideX = hx - 6
	local botY = -hy + 7
	local midY = (botY + rLast.laneY) / 2

	if entrySide == "left" and w >= 2 then
		-- Left-side horizontal P-shape: street stub sticks out -X parallel to the station
		-- Upper lane (-X) exits straight from the boarding row; lower lane (+X) loops under the island
		g.entryAxis = "x"
		g.entryDir = -1
		g.sideStubY = rLast.laneY - 2.5
		g.sideStubInX = -hx + R.ENTRY
		g.inbound = {
			{ g.sideStubInX, g.sideStubY - 2.5, 0 },
			{ -hx + 16, botY, 0 },
			{ hx - 14, botY, 0 },
			{ sideX, midY, 0 },
			{ endX, rLast.laneY, 0 },
		}
		g.outbound = { { -endX, rLast.laneY, 0 }, { g.sideStubInX, g.sideStubY + 2.5, 0 } }
		g.inStartDir, g.inEndDir = { 1, 0, 0 }, (#g.rows == 1) and { -1, 0, 0 } or { 0, 1, 0 }
		g.outStartDir, g.outEndDir = { -1, 0, 0 }, { -1, 0, 0 }
		g.island = { -(hx - 17), botY + 3.5, hx - 17, g.sideStubY - 5.5 }
	elseif entrySide == "right" and w >= 2 then
		-- Right-side horizontal P-shape: street stub sticks out +X parallel to the station
		-- Upper lane (-X) enters straight into the boarding row; lower lane (+X) loops under the island
		g.entryAxis = "x"
		g.entryDir = 1
		g.sideStubY = rLast.laneY - 2.5
		g.sideStubInX = hx - R.ENTRY
		g.inbound = { { g.sideStubInX, g.sideStubY + 2.5, 0 }, { endX, rLast.laneY, 0 } }
		g.outbound = {
			{ -endX, rLast.laneY, 0 },
			{ -sideX, midY, 0 },
			{ -(hx - 14), botY, 0 },
			{ hx - 16, botY, 0 },
			{ g.sideStubInX, g.sideStubY - 2.5, 0 },
		}
		g.inStartDir, g.inEndDir = { -1, 0, 0 }, { -1, 0, 0 }
		g.outStartDir, g.outEndDir = (#g.rows == 1) and { -1, 0, 0 } or { 0, -1, 0 }, { 1, 0, 0 }
		g.island = { -(hx - 17), botY + 3.5, hx - 17, g.sideStubY - 5.5 }
	else
		-- Center T-shape (bottom -Y street stub)
		g.entryAxis = "y"
		g.entryDir = -1
		local cMidY = (g.entryY + 4 + rLast.laneY) / 2
		g.inbound = { { 2.5, g.entryY, 0 }, { hx - 9, g.entryY + 4, 0 }, { sideX, cMidY, 0 }, { endX, rLast.laneY, 0 } }
		g.outbound = {}
		for i = #g.inbound, 1, -1 do
			local p = g.inbound[i]
			g.outbound[#g.outbound + 1] = { -p[1], p[2], 0 }
		end
		g.inStartDir, g.inEndDir = { 0, 1, 0 }, (#g.rows == 1) and { -1, 0, 0 } or { 0, 1, 0 }
		g.outStartDir, g.outEndDir = (#g.rows == 1) and { -1, 0, 0 } or { 0, -1, 0 }, { 0, -1, 0 }
		g.island = { -(hx - 13), g.entryY + 7, hx - 13, rLast.laneY - 3.5 }
	end
	return g
end

-- Lanes ------------------------------------------------------------------

-- Straight polyline lane; every point becomes a shared node.
function layout.makeLane(points, width, linkable, localTransf)
	local nodes = {}
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local t = { b[1] - a[1], b[2] - a[2], b[3] - a[3] }
		nodes[#nodes + 1] = { { a[1], a[2], a[3] }, t, width }
		nodes[#nodes + 1] = { { b[1], b[2], b[3] }, t, width }
	end
	return {
		transf = localTransf or transf.identity(),
		nodes = nodes,
		speedLimit = 20,
		transportModes = { "PERSON" },
		linkable = linkable and true or false,
	}
end

-- Adds a lane to station (cargoStation) and returns its 0-based index.
function layout.addLane(station, points, width, linkable, localTransf)
	table.insert(station.laneLists, layout.makeLane(points, width, linkable, localTransf))
	return #station.laneLists - 1
end

-- Smooth lane through points (Catmull-Rom tangents; t0 / t1 = optional unit tangents at the ends),
-- for vehicles. Every point becomes a shared node, so lanes meeting at a point connect.
function layout.addCurveLane(station, points, width, modes, t0, t1, localTransf)
	local n = #points
	local function unit(v)
		local l = math.sqrt(v[1] * v[1] + v[2] * v[2] + v[3] * v[3])
		return l > 1e-9 and { v[1] / l, v[2] / l, v[3] / l } or { 0, 0, 0 }
	end
	local tangents = {}
	for i = 1, n do
		local a, b = points[math.max(i - 1, 1)], points[math.min(i + 1, n)]
		tangents[i] = unit({ b[1] - a[1], b[2] - a[2], b[3] - a[3] })
	end
	if t0 then tangents[1] = unit(t0) end
	if t1 then tangents[n] = unit(t1) end
	local nodes = {}
	for i = 1, n - 1 do
		local a, b = points[i], points[i + 1]
		local len = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2)
		local ta, tb = tangents[i], tangents[i + 1]
		nodes[#nodes + 1] = { { a[1], a[2], a[3] }, { ta[1] * len, ta[2] * len, ta[3] * len }, width }
		nodes[#nodes + 1] = { { b[1], b[2], b[3] }, { tb[1] * len, tb[2] * len, tb[3] * len }, width }
	end
	table.insert(station.laneLists, {
		transf = localTransf or transf.identity(),
		nodes = nodes,
		speedLimit = 20,
		transportModes = modes,
		linkable = false,
	})
	return #station.laneLists - 1
end

-- Track edges ------------------------------------------------------------

function layout.findOrMakeEdgeList(result, template, catenary, edgeType, edgeTypeName)
	for k, v in ipairs(result.edgeLists) do
		if v.params.type == template and v.edgeType == edgeType and v.edgeTypeName == edgeTypeName then return k end
	end
	table.insert(result.edgeLists, {
		type = "TRACK",
		params = { type = template },
		edgeType = edgeType,
		edgeTypeName = edgeTypeName,
		edges = {},
		snapNodes = {},
		tag2nodes = {},
	})
	table.insert(result.edgeListHasCatenary, catenary and true or false)
	return #result.edgeLists
end

-- Same edge pattern as vanilla trainstationutil.makeTrack (6 edges per 40 m segment).
-- Returns { list = edgeListIndex, nedges = firstNodeIndex }.
-- opts: { z = height, edgeType = "BRIDGE"/"TUNNEL"/nil, edgeTypeName = res }
function layout.addTrackEdges(result, x, y, tag, template, catenary, snapStart, snapEnd, opts)
	opts = opts or {}
	local z = opts.z or 0
	local n = layout.findOrMakeEdgeList(result, template, catenary, opts.edgeType, opts.edgeTypeName)
	local el = result.edgeLists[n]
	local nedges = #el.edges
	local e = el.edges
	e[nedges + 1] = { { x, y - 18, z }, { 0, -2, 0 } }
	e[nedges + 2] = { { x, y - 20, z }, { 0, -2, 0 } }
	e[nedges + 3] = { { x, y - 2, z }, { 0, -16, 0 } }
	e[nedges + 4] = { { x, y - 18, z }, { 0, -16, 0 } }
	e[nedges + 5] = { { x, y, z }, { 0, -2, 0 } }
	e[nedges + 6] = { { x, y - 2, z }, { 0, -2, 0 } }
	e[nedges + 7] = { { x, y, z }, { 0, 2, 0 } }
	e[nedges + 8] = { { x, y + 2, z }, { 0, 2, 0 } }
	e[nedges + 9] = { { x, y + 2, z }, { 0, 16, 0 } }
	e[nedges + 10] = { { x, y + 18, z }, { 0, 16, 0 } }
	e[nedges + 11] = { { x, y + 18, z }, { 0, 2, 0 } }
	e[nedges + 12] = { { x, y + 20, z }, { 0, 2, 0 } }
	el.maxNodeSnapAngle = 60.0

	if snapStart then table.insert(el.snapNodes, nedges + 1) end
	if snapEnd then table.insert(el.snapNodes, nedges + 11) end

	el.tag2nodes[tag] = el.tag2nodes[tag] or {}
	for k = 0, 11 do table.insert(el.tag2nodes[tag], nedges + k) end

	return { list = n, nedges = nedges }
end

-- Ground faces -----------------------------------------------------------

function layout.rectFace(x0, y0, x1, y1)
	return {
		{ x0, y0, 0, 1 },
		{ x1, y0, 0, 1 },
		{ x1, y1, 0, 1 },
		{ x0, y1, 0, 1 },
	}
end

layout.GROUND_MODES_PLATFORM = {
	{ type = "FILL", key = "jpst_station::/stations/jpst/jpst_platform_floor.gtex" },
	{ type = "STROKE_OUTER", key = "::/infrastructure/street/shared/street_border.gtex" },
}

return layout
