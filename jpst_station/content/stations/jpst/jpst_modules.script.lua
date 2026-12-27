local vec3 = require "::/scripts/vec3.tl"
local transf = require "::/scripts/mat4.tl"
local modulesutil = require "::/scripts/construction/modulesutil.lua"
local layout = require "jpst_station::/scripts/jpst/layout.lua"

local H = layout.PLATFORM_HEIGHT
local UZ = layout.UNDERGROUND_Z
local EZ = layout.ELEVATED_Z
local ELEVATED = layout.LEVEL.ELEVATED
local DECK_DEPTH = 2.4
local DECK_MODEL = "::/infrastructure/bridge/concrete/c_6_rep_rep.mdl"
local FLOOR_DECK_MODEL = "jpst_station::/stations/jpst/perron/jpst_deck.mdl"
local DECK_THICK = 0.8
local GATE_MODEL = "jpst_station::/stations/jpst/perron/jpst_gate.mdl"
local GATE_Y = 3.5 -- ticket gate line on the 2F concourse, in front of each ramp
local PILLAR_MODEL = "::/infrastructure/bridge/concrete/c_pillar_small_rep_m.mdl"
local TERMINAL_LANE_WIDTH = 2.4
local LANE_WIDTH = 3

-- column-major 4x4 product a * b on plain tables or mat4 values
local function mul16(a, b)
	local r = {}
	for c = 0, 3 do
		for i = 1, 4 do
			r[c * 4 + i] = a[i] * b[c * 4 + 1] + a[4 + i] * b[c * 4 + 2] + a[8 + i] * b[c * 4 + 3] + a[12 + i] * b[c * 4 + 4]
		end
	end
	return r
end

local function addModelTo(list, id, transform, localTransf, tag)
	table.insert(list, { id = id, transf = mul16(transform, localTransf), tag = tag })
end

-- The vanilla pier piece c_pillar_small_rep_m (x +-1.056, y 0..3, z 0..4) only has its two +-X faces
-- (the end caps are separate pieces), so a closed vertical box is two of them crossed at 90 degrees.
local PILLAR_SECTION, PILLAR_LENGTH, PILLAR_HEIGHT = 2.112, 3, 4
local function addColumn(cs, transform, x0, x1, y0, y1, z0, z1, tag)
	local sx, sy, sz = x1 - x0, y1 - y0, (z1 - z0) / PILLAR_HEIGHT
	addModelTo(cs.models, PILLAR_MODEL, transform,
		{ sx / PILLAR_SECTION, 0, 0, 0, 0, sy / PILLAR_LENGTH, 0, 0, 0, 0, sz, 0, (x0 + x1) / 2, y0, z0, 1 }, tag)
	addModelTo(cs.models, PILLAR_MODEL, transform,
		{ 0, sy / PILLAR_SECTION, 0, 0, -sx / PILLAR_LENGTH, 0, 0, 0, 0, 0, sz, 0, x1, (y0 + y1) / 2, z0, 1 }, tag)
end

-- perron models run along local X (0..40); rotate so they run along Y (-20..20)
local function perronTransf(x)
	return transf.rotZTransl(math.rad(90), vec3.new(x, -20, 0))
end

-- vanilla platform furniture faces along local X, so turn it to run along Y like the perrons
local function signTransf(s)
	return transf.rotZTransl(math.rad(90 + (s.rotZ or 0)), vec3.new(s.x or 0, s.y or 0, s.z or 0))
end

local function lift(localTransf, z)
	if z == 0 then return localTransf end
	return transf.mul(transf.transl(vec3.new(0, 0, z)), localTransf)
end

local function addBox(target, transform, x0, y0, x1, y1, halfHeight, alignType, modes, colliderZ)
	local face = layout.rectFace(x0, y0, x1, y1)
	modulesutil.TransformFaces(transform, face)
	table.insert(target.terrainAlignmentLists, { type = alignType or "EQUAL", faces = { face } })
	if modes then
		table.insert(target.groundFaces, { face = face, modes = modes })
	end
	if halfHeight then
		table.insert(target.colliders, {
			type = "BOX",
			transf = transf.mul(transform, transf.transl(vec3.new((x0 + x1) / 2, (y0 + y1) / 2, colliderZ or 0))),
			params = { halfExtents = { (x1 - x0) / 2, (y1 - y0) / 2, halfHeight } },
		})
	end
end

-- Underground passage grid shared by every track/platform cell:
-- along the row centre (x=0) and across the row at the segment centre (y=0).
local function addUnderground(cs, transform, rowWidth, extraX)
	local xs = { -rowWidth / 2, 0, rowWidth / 2 }
	if extraX and extraX ~= 0 then table.insert(xs, extraX) end
	table.sort(xs)
	local cross = {}
	for _, x in ipairs(xs) do table.insert(cross, { x, 0, UZ }) end
	layout.addLane(cs, cross, LANE_WIDTH, false, transform)
	layout.addLane(cs, { { 0, -20, UZ }, { 0, 0, UZ }, { 0, 20, UZ } }, LANE_WIDTH, false, transform)
end

-- Ground-level concourse under elevated rows: cross lane at y=0, a short lane along the row at x=cx,
-- and stairs down to the underground passage so elevated rows reach ground rows and buildings.
local function addConcourse(cs, transform, rowWidth, cx)
	local xs = { -rowWidth / 2, 0, rowWidth / 2 }
	if cx ~= 0 then table.insert(xs, cx) end
	table.sort(xs)
	local cross = {}
	for _, x in ipairs(xs) do table.insert(cross, { x, 0, 0 }) end
	layout.addLane(cs, cross, LANE_WIDTH, false, transform)
	layout.addLane(cs, { { cx, -20, 0 }, { cx, -8, 0 }, { cx, 0, 0 }, { cx, 20, 0 } }, LANE_WIDTH, false, transform)
	layout.addLane(cs, { { cx, -8, 0 }, { cx, -4, -2 }, { cx, 0, UZ } }, LANE_WIDTH, false, transform)
end

-- Stand-in viaduct deck under an elevated platform (the tracks get theirs from the bridge edges).
local function addViaduct(cs, transform, w, z, tag)
	local deck = transf.scaleXYZRotZTransl(vec3.new(40 / 6, w / 4, 1), math.rad(90), vec3.new(w / 2, -20, z))
	addModelTo(cs.models, DECK_MODEL, transform, deck, tag)
end

-- Track ---------------------------------------------------------------------

-- Elevated slots sit at z = levelZ(level) so they are clickable on the viaduct; module code works from ground level.
local function groundTransf(t)
	local g = {}
	for i = 1, 16 do g[i] = t[i] end
	g[15] = 0
	return g
end

local function updateTrack(captureParams, result, transform, tag, slotId, addModel, constrParams)
	if result.jpst.layout.ignored[slotId] then return end
	local J = result.jpst
	local L = J.layout
	local _, level, row, seg = layout.decode(slotId)
	local elevated = layout.isElevatedLevel(level)
	local z = layout.levelZ(level)
	if elevated then transform = groundTransf(transform) end

	local opts = nil
	if elevated then
		opts = { z = z, edgeType = "BRIDGE", edgeTypeName = layout.BRIDGE_TYPE }
	end
	local reg = layout.addTrackEdges(result, transform[13], transform[14], tag,
		captureParams.template, captureParams.catenary,
		not layout.isTrack(L, row, seg - 1), not layout.isTrack(L, row, seg + 1), opts)
	J.tracks[row] = J.tracks[row] or {}
	J.tracks[row][seg] = reg

	local w = layout.width(L, row)
	if elevated then
		addBox(result.cargoStation, transform, -w / 2, -20, w / 2, 20, nil, "EQUAL", layout.GROUND_MODES_PLATFORM)
		addConcourse(result.cargoStation, transform, w, 0)
	else
		addBox(result, transform, -w / 2, -20, w / 2, 20, nil, "EQUAL", nil)
	end
	addUnderground(result.cargoStation, transform, w)
end

local function getModelsTrack(captureParams, params)
	return {}
end

-- Platform ------------------------------------------------------------------

-- The platform edge facing a track gets the concrete strip, tactile paving and screen doors; an edge without a
-- track is plain floor. Mesh +y is script -x, i.e. the row-1 side. Models for the other cases carry a suffix.
local function trackSideSuffix(L, row, seg)
	local lv = layout.rowLevel(L, row)
	local a = layout.isTrack(L, row - 1, seg) and layout.rowLevel(L, row - 1) == lv
	local b = layout.isTrack(L, row + 1, seg) and layout.rowLevel(L, row + 1) == lv
	if a and b then return "" end
	if a then return "_p" end
	if b then return "_m" end
	return "_n"
end

local function sideModel(id, suffix)
	if suffix == "" or not (id:find("jpst_perron_", 1, true) or id:find("jpst_pdoor_", 1, true)) then return id end
	return (id:gsub("%.mdl$", suffix .. ".mdl"))
end

local function updatePlatform(captureParams, result, transform, tag, slotId, addModel, constrParams)
	if result.jpst.layout.ignored[slotId] then return end
	local cs = result.cargoStation
	local J = result.jpst
	local L = J.layout
	local _, level, row, seg = layout.decode(slotId)
	local cfg = captureParams
	local w = cfg.width
	-- the stairs module in the slot above switches this cell to the stair-bearing platform models
	-- when descending to B1F (1F) or 1F (2F elevated, or 3F high without a 2F concourse)
	local withStairs = layout.hasDownStairs(L, row, seg)
	local sx = withStairs and cfg.stairsX or nil
	local elevated = layout.isElevatedLevel(level)
	if elevated then transform = groundTransf(transform) end
	local z = layout.levelZ(level)
	local top = z + H
	local stairY = 7.5

	local suffix = trackSideSuffix(L, row, seg)
	for _, m in ipairs(withStairs and cfg.stairModels or cfg.models) do
		addModelTo(cs.models, sideModel(m.id, suffix), transform, lift(perronTransf(m.x), z), tag)
	end
	local roofed = layout.hasRoof(L, row, seg)
	for _, s in ipairs(cfg.signs or {}) do
		if not (s.roofless and roofed) then
			-- labelText is keyed by the 0-based index into cargoStation.models; the hook fills it
			if s.label then table.insert(J.signs, { index = #cs.models, label = s.label, row = row, seg = seg }) end
			addModelTo(cs.models, s.id, transform, lift(signTransf(s), z), tag)
		end
	end
	-- neighbours must share the level to count (rows are single-level, so checking the row is enough)
	if not layout.isPlatform(L, row, seg - 1) then
		addModelTo(cs.models, cfg.endModel, transform, lift(transf.rotZTransl(math.rad(-90), vec3.new(0, -20, 0)), z), tag)
	end
	if not layout.isPlatform(L, row, seg + 1) then
		addModelTo(cs.models, cfg.endModel, transform, lift(transf.rotZTransl(math.rad(90), vec3.new(0, 20, 0)), z), tag)
	end
	if cfg.borderModel then
		local myLevel = layout.rowLevel(L, row)
		if layout.isTrack(L, row - 1, seg) and layout.rowLevel(L, row - 1) == myLevel then
			addModelTo(cs.models, cfg.borderModel, transform, lift(transf.rotZTransl(math.rad(90), vec3.new(-(w - 5) / 2, -20, 0)), z), tag)
		end
		if layout.isTrack(L, row + 1, seg) and layout.rowLevel(L, row + 1) == myLevel then
			addModelTo(cs.models, cfg.borderModel, transform, lift(transf.rotZTransl(math.rad(270), vec3.new((w - 5) / 2, 20, 0)), z), tag)
		end
	end

	if elevated then
		addViaduct(cs, transform, w, z, tag)
		addBox(cs, transform, -w / 2, -20, w / 2, 20, 3, "EQUAL", layout.GROUND_MODES_PLATFORM, z)
	else
		addBox(cs, transform, -w / 2, -20, w / 2, 20, 6, "EQUAL", layout.GROUND_MODES_PLATFORM)
	end

	-- Terminal lanes 1 m inside each platform edge (same node layout as vanilla: 4 edges).
	local xm, xp = -(w / 2 - 1), w / 2 - 1
	local function edgeLane(x)
		return layout.addLane(cs, {
			{ x, 20, top }, { x, stairY, top }, { x, 0, top }, { x, -stairY, top }, { x, -20, top },
		}, TERMINAL_LANE_WIDTH, false, transform)
	end
	local minus = edgeLane(xm)
	local plus = edgeLane(xp)
	J.platforms[row] = J.platforms[row] or {}
	J.platforms[row][seg] = { minus = minus, plus = plus }

	if sx and elevated then
		for _, y in ipairs({ -stairY, stairY }) do
			layout.addLane(cs, { { xm, y, top }, { sx, y, top }, { xp, y, top } }, LANE_WIDTH, false, transform)
			-- follow the stair model (it descends towards the segment centre like the vanilla underpass),
			-- then turn back under the deck and descend outward to the concourse at the segment end
			local dir = (y < 0) and -1 or 1
			local turn = { sx, dir * 1, z - DECK_DEPTH }
			layout.addLane(cs, { { sx, y, top }, { sx, y * 2 / 3, top }, turn }, LANE_WIDTH, false, transform)
			layout.addLane(cs, { turn, { sx, dir * 20, 0 } }, LANE_WIDTH, false, transform)
		end
	elseif sx then
		for _, y in ipairs({ -stairY, stairY }) do
			layout.addLane(cs, { { xm, y, top }, { sx, y, top }, { xp, y, top } }, LANE_WIDTH, false, transform)
			-- same shape as the vanilla underpass stairs: walk in at platform level, descend to y=0, then drop to the passage
			local mid = (y < 0) and -2 or -3
			layout.addLane(cs, { { sx, y, top }, { sx, y * 2 / 3, top }, { sx, 0, mid }, { sx, 0, UZ } }, LANE_WIDTH, false, transform)
		end
	else
		layout.addLane(cs, { { xm, 0, top }, { xp, 0, top } }, LANE_WIDTH, false, transform)
	end

	if elevated then
		addConcourse(cs, transform, layout.width(L, row), sx or 0)
	end
	addUnderground(cs, transform, layout.width(L, row), sx)
end

local function getModelsPlatform(captureParams, params)
	local res = {}
	for _, m in ipairs(captureParams.models) do
		table.insert(res, { id = m.id, transf = perronTransf(m.x) })
	end
	table.insert(res, { id = captureParams.endModel, transf = transf.rotZTransl(math.rad(-90), vec3.new(0, -20, 0)) })
	table.insert(res, { id = captureParams.endModel, transf = transf.rotZTransl(math.rad(90), vec3.new(0, 20, 0)) })
	for _, s in ipairs(captureParams.signs or {}) do
		table.insert(res, { id = s.id, transf = signTransf(s) })
	end
	return res
end

-- Platform stairs (階段) ---------------------------------------------------------
-- The module draws the stairwell walls and steps (so it can be picked and removed on its own); the platform in
-- the same cell reads layout.hasStairs and draws the floor with the openings and the lanes down to the passage.

local STAIRWELL_MODEL = "jpst_station::/stations/jpst/perron/jpst_stairwell.mdl"
local CONCOURSE_WALL_MODEL = "jpst_station::/stations/jpst/perron/jpst_concourse_wall.mdl"
local buildConcourse
local DEFAULT_CONCOURSE_CFG = {
	roof = { height = 4.5, depthScale = 0.6 },
	pillars = { height = 4.5, width = 0.45, step = 10 },
	walls = { height = 4.5, clearance = 2.4, minLen = 1.5 },
}

local function stairsX(w)
	return w > 5 and -2.5 or 0
end

local function updateStairs(captureParams, result, transform, tag, slotId)
	local L = result.jpst.layout
	if L.ignored[slotId] then return end
	local _, level, row, seg = layout.decode(slotId)
	if layout.hasDownStairs(L, row, seg) then
		local z = layout.levelZ(level)
		local T = layout.slotTransf(L, row, seg, layout.LEVEL.GROUND)
		addModelTo(result.cargoStation.models, STAIRWELL_MODEL, T, lift(perronTransf(stairsX(layout.width(L, row))), z), tag)
	elseif L.concourseActive[seg] and not L.concourses[seg] then
		result.jpst.concourseBuilt = result.jpst.concourseBuilt or {}
		if not result.jpst.concourseBuilt[seg] then
			result.jpst.concourseBuilt[seg] = true
			buildConcourse(DEFAULT_CONCOURSE_CFG, result, seg, tag)
		end
	end
end

local function getModelsStairs()
	return { { id = STAIRWELL_MODEL, transf = perronTransf(0) } }
end

-- Platform screen doors (ホームドア) -------------------------------------------------
-- Glass panels with a door opening every 4 m along both platform edges; a separate module so it does not
-- multiply the platform skins.

local PDOOR_MODELS = {
	[5] = "jpst_station::/stations/jpst/perron/jpst_pdoor_5.mdl",
	[10] = "jpst_station::/stations/jpst/perron/jpst_pdoor_10.mdl",
}

local function updatePdoors(captureParams, result, transform, tag, slotId)
	local L = result.jpst.layout
	if L.ignored[slotId] then return end
	local _, level, row, seg = layout.decode(slotId)
	local z = layout.levelZ(level)
	local T = layout.slotTransf(L, row, seg, layout.LEVEL.GROUND)
	local suffix = trackSideSuffix(L, row, seg)
	if suffix == "_n" then return end
	local model = sideModel(PDOOR_MODELS[layout.width(L, row) > 5 and 10 or 5], suffix)
	addModelTo(result.cargoStation.models, model, T, lift(perronTransf(0), z), tag)
end

local function getModelsPdoors()
	return { { id = PDOOR_MODELS[5], transf = perronTransf(0) } }
end

-- Hanging signs (駅名標・番線表示) ----------------------------------------------------
-- One slot per platform cell; the module params name the models:
--   hangSign: station-name board (mesh x 0..40, hangs at the centre line), trackSign: track-number board.
-- The signs hang from the roof underside, so nothing is drawn without a roof that sets metadata.jpst_sign_z.

-- faces point along the track (like the vanilla number sign), turned about the model centre (mesh x 20)
local function trackSignTransf(x, z)
	local turn = transf.mul(transf.rotZTransl(math.rad(90), vec3.new(20, 0, 0)), transf.transl(vec3.new(-20, 0, 0)))
	return transf.mul(transf.mul(transf.transl(vec3.new(x or 0, -14, z)), perronTransf(0)), turn)
end

local function updateSigns(captureParams, result, transform, tag, slotId)
	local L = result.jpst.layout
	if L.ignored[slotId] then return end
	local cfg = captureParams or {}
	local _, level, row, seg = layout.decode(slotId)
	local sz = L.signZ[row] and L.signZ[row][seg]
	if not sz then return end
	local z = layout.levelZ(level)
	local cs = result.cargoStation
	local T = layout.slotTransf(L, row, seg, layout.LEVEL.GROUND)
	if cfg.hangSign then
		-- over the platform centre line, faces toward the tracks
		table.insert(result.jpst.signs, { index = #cs.models, label = "name", row = row, seg = seg })
		addModelTo(cs.models, cfg.hangSign, T, lift(transf.mul(transf.transl(vec3.new(0, 0, sz)), perronTransf(0)), z), tag)
	end
	if cfg.trackSign then
		-- one sign per track side, hung 3 m in from the platform edge (centre line if the platform is narrow)
		local half = layout.width(L, row) / 2
		local off = half >= 5 and half - 3 or half / 2
		for _, side in ipairs({ -1, 1 }) do
			table.insert(result.jpst.signs, { index = #cs.models, label = "number1", row = row, seg = seg, side = side })
			addModelTo(cs.models, cfg.trackSign, T, lift(trackSignTransf(side * off, sz), z), tag)
		end
	end
end

local function getModelsSigns(captureParams)
	local cfg = captureParams or {}
	local res = {}
	if cfg.hangSign then
		table.insert(res, { id = cfg.hangSign, transf = transf.mul(transf.transl(vec3.new(0, 0, 4.1)), perronTransf(0)) })
	end
	if cfg.trackSign then
		table.insert(res, { id = cfg.trackSign, transf = trackSignTransf(0, 4.1) })
	end
	return res
end

-- Platform roof (上家) ---------------------------------------------------------
-- Vanilla perron_5_roof models are 40 m long and cover a 5 m platform, so wider platforms get one per 5 m.
-- An end piece closes the roof where the next segment of the same platform has no roof.
-- params: roofModel, endModel (optional), arms (optional):
--   arms = { models = {{id, transf}, ...}, ys = {...}, z, section = {width, height}, strut = {width, z0} }
-- cover (optional): see addRoofCover.
-- An arm is a beam from the roof edge over the neighbouring track, so the overhead wire hangs from the roof
-- instead of from poles. `models` is one beam of unit size (x 0..1, y +-0.5, z -1..0); it is stretched to the
-- reach and the section. `z` is the top of the beam above the rail (the wire hangs at about 6.4 m).

local function roofXs(w)
	local xs = {}
	local n = math.max(1, math.floor(w / 5 + 0.5))
	for k = 0, n - 1 do xs[#xs + 1] = -w / 2 + 2.5 + 5 * k end
	return xs
end

local function addRoofArms(cs, T, z, tag, L, row, seg, level, arms)
	local w = layout.width(L, row)
	local sw, sh = arms.section[1], arms.section[2]
	local strut = arms.strut
	for _, side in ipairs({ -1, 1 }) do
		local nb = layout.get(L, row + side, seg)
		if nb and nb.kind == layout.KIND.TRACK and nb.level == level then
			local reach = math.abs(layout.centre(L, row + side) - layout.centre(L, row))
			local x0 = w / 2 - 0.3
			for _, y in ipairs(arms.ys) do
				-- a segment edge shared with the next roof is drawn once, by the next segment
				if y < layout.SEG_LEN / 2 - 0.01 or not layout.hasRoof(L, row, seg + 1) then
				-- side -1 is the same arm turned half a circle about the roof centre line
				local B = { side, 0, 0, 0, 0, side, 0, 0, 0, 0, 1, 0, 0, y, z, 1 }
				local S = { reach - x0, 0, 0, 0, 0, sw, 0, 0, 0, 0, sh, 0, x0, 0, arms.z, 1 }
				local BS = mul16(mul16(T, B), S)
				for _, m in ipairs(arms.models) do
					table.insert(cs.models, { id = m.id, transf = mul16(BS, m.transf), tag = tag })
				end
				if strut then
					addColumn(cs, mul16(T, B), w / 2 - 0.3 - strut.width, w / 2 - 0.3, -strut.width / 2, strut.width / 2,
						strut.z0, arms.z - sh, tag)
				end
				end
			end
		end
	end
end

-- Cover: the roof also spans the neighbouring tracks (Shinkansen style). The roof piece is stretched sideways and
-- lifted so it clears the trains and the wire. Between two roofed platforms each one covers its half of the
-- tracks (when the facing roof is not a cover roof as well, this one covers all of the tracks); towards the outside it reaches the far edge of the last track and gets columns there.
-- cover = { z = height of the roof underside above the rail, ys = column positions, column = width }
local function addRoofCover(cs, T, z, tag, L, row, seg, level, cfg)
	local cover = cfg.cover
	local w = layout.width(L, row)
	local c0 = layout.centre(L, row)
	for _, side in ipairs({ -1, 1 }) do
		local rr = row + side
		local last
		while true do
			local c = layout.get(L, rr, seg)
			if not (c and c.kind == layout.KIND.TRACK and c.level == level) then break end
			last = rr
			rr = rr + side
		end
		if last then
			local far = side * (layout.centre(L, last) - c0) + layout.width(L, last) / 2
			local shared = L.roofCover[rr] ~= nil and L.roofCover[rr][seg] == true
			local x1 = shared and (w / 2 + far) / 2 or far
			local x0 = w / 2 - 0.3
			local lz = cover.z - 4.25
			local k = (x1 - x0) / 5.28
			local mid = side * (x0 + x1) / 2
			local M = { 0, 1, 0, 0, -k, 0, 0, 0, 0, 0, 1, 0, mid, -20, z + lz, 1 }
			addModelTo(cs.models, cfg.roofModel, T, M, tag)
			if not shared then
				local cw = cover.column or 0.4
				for _, y in ipairs(cover.ys or { -10, 10 }) do
					local B = { side, 0, 0, 0, 0, side, 0, 0, 0, 0, 1, 0, 0, y, z, 1 }
					addColumn(cs, mul16(T, B), x1 - cw, x1, -cw / 2, cw / 2, 0, cover.z, tag)
				end
			end
			for _, y in ipairs(cover.ys or { -10, 10 }) do
				local Bc = { side, 0, 0, 0, 0, side, 0, 0, 0, 0, 1, 0, 0, y, z, 1 }
				addColumn(cs, mul16(T, Bc), w / 2 - 0.3 - 0.3, w / 2 - 0.3, -0.15, 0.15, 5.3, cover.z, tag)
			end
		end
	end
end

local function updateRoof(captureParams, result, transform, tag, slotId, addModel, constrParams)
	local L = result.jpst.layout
	if L.ignored[slotId] then return end
	local cfg = captureParams or {}
	local _, level, row, seg = layout.decode(slotId)
	local z = layout.levelZ(level)
	local cs = result.cargoStation
	local T = layout.slotTransf(L, row, seg, layout.LEVEL.GROUND)
	local closeMinus = cfg.endModel and not layout.hasRoof(L, row, seg - 1)
	local closePlus = cfg.endModel and not layout.hasRoof(L, row, seg + 1)
	if cfg.arms then addRoofArms(cs, T, z, tag, L, row, seg, level, cfg.arms) end
	if cfg.cover then addRoofCover(cs, T, z, tag, L, row, seg, level, cfg) end
	for _, x in ipairs(roofXs(layout.width(L, row))) do
		if cfg.roofModel then
			addModelTo(cs.models, cfg.roofModel, T, lift(perronTransf(x), z), tag)
		end
		if closeMinus then
			addModelTo(cs.models, cfg.endModel, T, lift(transf.rotZTransl(math.rad(-90), vec3.new(x, -20, 0)), z), tag)
		end
		if closePlus then
			addModelTo(cs.models, cfg.endModel, T, lift(transf.rotZTransl(math.rad(90), vec3.new(x, 20, 0)), z), tag)
		end
	end
end

local function getModelsRoof(captureParams, params)
	local cfg = captureParams or {}
	local res = {}
	if cfg.roofModel then table.insert(res, { id = cfg.roofModel, transf = perronTransf(0) }) end
	if cfg.endModel then
		table.insert(res, { id = cfg.endModel, transf = transf.rotZTransl(math.rad(-90), vec3.new(0, -20, 0)) })
		table.insert(res, { id = cfg.endModel, transf = transf.rotZTransl(math.rad(90), vec3.new(0, 20, 0)) })
	end
	return res
end

-- Building ------------------------------------------------------------------
-- Functional part of every station building; the look ("skin") comes from the module params, so other
-- mods can add buildings by shipping only a module file (see README "駅舎スキン").
-- Local frame: origin at the middle of the front, front edge (y=0) touches the outermost row, +X runs
-- along the tracks, the building extends towards -Y and the street side lies beyond y=-depth.
-- params: models = { "m.mdl" | { id=, transf={16} } | { id=, x=, y=, z=, rotZ=deg } , ... }
--         length (m, default 40*size-2), depth (m, default 17), height (collider, default 8)

local BUILDING_HALL_Y = -8

local function buildingModelTransf(m)
	if type(m) == "string" then return m, transf.identity() end
	if m.transf then return m.id, m.transf end
	return m.id, transf.rotZTransl(math.rad(m.rotZ or 0), vec3.new(m.x or 0, m.y or 0, m.z or 0))
end

local function buildingDims(cfg, size)
	return cfg.length or (layout.SEG_LEN * size - 2), cfg.depth or 17, cfg.height or 8
end

local function updateBuilding(captureParams, result, transform, tag, slotId, addModel, constrParams)
	local J = result.jpst
	local L = J.layout
	local b = L.buildings[slotId]
	if L.ignored[slotId] or not b then return end
	local cs = result.cargoStation
	local cfg = captureParams
	local size = b.size
	local len, depth, height = buildingDims(cfg, size)
	-- the layout (forecourt base line) uses metadata.jpst_depth; follow it so both agree
	if b.module and b.module.metadata and b.module.metadata.jpst_depth then depth = b.depth end
	transform = layout.buildingTransf(L, b.side, b.seg, size)

	for _, m in ipairs(cfg.models or {}) do
		local id, t = buildingModelTransf(m)
		addModelTo(cs.models, id, transform, t, tag)
	end
	addBox(cs, transform, -len / 2, -depth, len / 2, 0, height, "EQUAL", layout.GROUND_MODES_PLATFORM)

	-- local X of each covered segment centre
	local xs = {}
	for s = b.seg, b.seg + size - 1 do
		table.insert(xs, { s = s, x = layout.buildingLocalX(b.side, b.seg, size, s) })
	end
	table.sort(xs, function(a, c) return a.x < c.x end)

	-- street side (linkable) -> hall -> one access per covered segment
	local streetY = -(depth - 3)
	local half = math.max(len / 2 - 1, 1)
	local street, hall = { { -half, streetY, 0 } }, {}
	for _, e in ipairs(xs) do
		if e.x > -half + 0.01 and e.x < half - 0.01 then table.insert(street, { e.x, streetY, 0 }) end
		table.insert(hall, { e.x, BUILDING_HALL_Y, 0 })
	end
	table.insert(street, { half, streetY, 0 })
	layout.addLane(cs, street, LANE_WIDTH, true, transform)
	if #hall > 1 then layout.addLane(cs, hall, LANE_WIDTH, false, transform) end

	for _, e in ipairs(xs) do
		local x = e.x
		layout.addLane(cs, { { x, streetY, 0 }, { x, BUILDING_HALL_Y, 0 } }, LANE_WIDTH, false, transform)
		-- gap between the building front and this segment's outer row edge
		local xL, xR = layout.segEdges(L, e.s)
		local gap = (b.side == layout.SIDE.MINUS_X) and (xL - b.front) or (b.front - xR)
		if gap < 0.01 then gap = 0 end
		-- underground passage at the row edge
		layout.addLane(cs, { { x, BUILDING_HALL_Y, 0 }, { x, -4, -2 }, { x, 0, UZ } }, LANE_WIDTH, false, transform)
		if gap > 0 then
			layout.addLane(cs, { { x, 0, UZ }, { x, gap, UZ } }, LANE_WIDTH, false, transform)
		end
		-- direct ground-level access to the outermost row
		local sg = L.segs[e.s]
		local row = (b.side == layout.SIDE.MINUS_X) and sg.minRow or sg.maxRow
		if layout.isElevated(L, row) then
			layout.addLane(cs, { { x, BUILDING_HALL_Y, 0 }, { x, gap, 0 } }, LANE_WIDTH, false, transform)
		elseif layout.isPlatform(L, row, e.s) then
			layout.addLane(cs, { { x, BUILDING_HALL_Y, 0 }, { x, gap - 2, H }, { x, gap + 1, H } }, LANE_WIDTH, false, transform)
		end
	end
end

-- Concourse (橋上駅舎 + 自由通路) -----------------------------------------------
-- One module per segment, 2F floor at CZ spanning every ground row. Platforms reach it by ramps
-- from both segment ends; each outer side either drops into the station building or into a public
-- exit stair that ends at a linkable (street) lane, so the passage also works as a free walkway.

local CZ = layout.CONCOURSE_Z
local CHW = layout.CONCOURSE_HALF_WIDTH
local CONCOURSE_OVERHANG = 4 -- deck beyond the outer row edge
local EXIT_RUN = 16          -- horizontal run of the exit stair (9 m drop)
local RAMP_WIDTH = 3
local RAMP_DEPTH_SCALE = 0.6

-- Stretch the 6 x 4 m concrete deck piece (local X 0..6, Y 0..4, top at z=0) between two points.
local function beamTransf(p0, p1, width, depthScale)
	local dx, dy, dz = p1[1] - p0[1], p1[2] - p0[2], p1[3] - p0[3]
	local hl = math.sqrt(dx * dx + dy * dy)
	local hx, hy = dx / hl, dy / hl
	local yx, yy = -hy, hx
	local zx, zy, zz = -dz * hx, -dz * hy, dx * hx + dy * hy
	local zl = math.sqrt(zx * zx + zy * zy + zz * zz)
	local ds = (depthScale or 1) / zl
	local hw = width / 2
	return {
		dx / 6, dy / 6, dz / 6, 0,
		yx * width / 4, yy * width / 4, 0, 0,
		zx * ds, zy * ds, zz * ds, 0,
		p0[1] - yx * hw, p0[2] - yy * hw, p0[3], 1,
	}
end

-- { models = { { id =, transf = }, ... } } or a single { id =, transf = | rotZ =, scale =, offset = }
local function skinParts(spec)
	if spec.models then return spec.models end
	if not spec.id then return {} end
	local t = spec.transf
	if not t then
		local sc, off = spec.scale or { 1, 1, 1 }, spec.offset or { 0, 0 }
		t = transf.scaleXYZRotZTransl(vec3.new(sc[1], sc[2], sc[3]), math.rad(spec.rotZ or 0), vec3.new(off[1], off[2], 0))
	end
	return { { id = spec.id, transf = t } }
end

-- Free X intervals along [xMin, xMax] after carving out [c - clearance, c + clearance] around each platform centre.
local function concourseShopSpans(xMin, xMax, platformXs, clearance, minLen)
	local xs = {}
	for _, c in ipairs(platformXs) do xs[#xs + 1] = c end
	table.sort(xs)
	local spans, cur = {}, xMin
	for _, c in ipairs(xs) do
		local stop = c - clearance
		if stop - cur >= minLen then spans[#spans + 1] = { cur, stop } end
		cur = math.max(cur, c + clearance)
	end
	if xMax - cur >= minLen then spans[#spans + 1] = { cur, xMax } end
	return spans
end

-- Build the 2F concourse in `seg` using skin config `cfg`:
--   halfWidth = concourse half-width along Y (default 5 m; commercial skins can widen e.g. 7.5 m)
--   roof = { height = 4.5, depthScale = 0.6 } (full-span roof slab above CZ)
--   pillars = { height = 4.5, width = 0.45, step = 10 } (side wall columns avoiding platform ramp openings)
--   shops = { models = {{ id, transf }, ...}, depth = 3.2, height = 3.6, clearance = 2.6, minLen = 3.0 }
--           (unit cube X 0..1 along span, Y 0..1 depth, Z 0..1 height; placed along both sides over the tracks)
--   hallModels = models relative to concourse centre ((deckL + deckR) / 2, 0, CZ)
buildConcourse = function(cfg, result, seg, tag)
	local cs = result.cargoStation
	local L = result.jpst.layout
	local s = L.segs[seg]
	if not s then return end
	cfg = cfg or {}
	local hw = cfg.halfWidth or CHW
	local gateY = math.max(1.5, hw - 1.5)
	-- work in station X / absolute Z, segment-local Y
	local T = transf.transl(vec3.new(0, layout.segY(seg), 0))
	local xL, xR = layout.segEdges(L, seg)
	-- front X of the building covering this segment on each side (may lie beyond this segment's rows)
	local front = {}
	for _, side in ipairs({ layout.SIDE.MINUS_X, layout.SIDE.PLUS_X }) do
		local bid = L.buildingAt[side][seg]
		front[side] = bid and L.buildings[bid].front or nil
	end
	local hasBuilding = { [layout.SIDE.MINUS_X] = front[0] ~= nil, [layout.SIDE.PLUS_X] = front[1] ~= nil }
	local deckL = front[layout.SIDE.MINUS_X] or xL - CONCOURSE_OVERHANG
	local deckR = front[layout.SIDE.PLUS_X] or xR + CONCOURSE_OVERHANG

	addModelTo(cs.models, FLOOR_DECK_MODEL, T, beamTransf({ deckL, 0, CZ }, { deckR, 0, CZ }, hw * 2), tag)
	local pierH = CZ - DECK_THICK
	local function pier(x)
		for _, y in ipairs({ -hw + 1.5, hw - 1.5 }) do
			addColumn(cs, T, x - 1, x + 1, y - 1, y + 1, 0, pierH, tag)
		end
	end

	-- 2F walkway across the station (nodes at every connected platform and at both ends)
	local cross = { deckL, deckR }
	local platformRows = layout.concoursePlatforms(L, seg)
	local platformXs = {}
	for _, pr in ipairs(platformRows) do
		local c = layout.centre(L, pr.row)
		table.insert(cross, c)
		table.insert(platformXs, c)
	end
	table.sort(cross)
	local pts = {}
	for i, x in ipairs(cross) do
		if i == 1 or x - cross[i - 1] > 0.01 then table.insert(pts, { x, 0, CZ }) end
	end
	layout.addLane(cs, pts, LANE_WIDTH, false, T)

	-- ramps from both platform ends to the 2F deck (up from 1F ground, down from 3F high)
	local gatesMode = cfg.gates or "none"
	for _, pr in ipairs(platformRows) do
		local c = layout.centre(L, pr.row)
		local top = layout.levelZ(pr.cell.level) + H
		local w = (pr.cell.module.metadata and pr.cell.module.metadata.jpst_width) or layout.width(L, pr.row)
		local xm, xp = c - (w / 2 - 1), c + (w / 2 - 1)
		pier(c)
		layout.addLane(cs, { { c, -hw, CZ }, { c, 0, CZ }, { c, hw, CZ } }, LANE_WIDTH, false, T)
		for _, dir in ipairs({ -1, 1 }) do
			local yEnd = dir * 20
			-- the boundary cross lane is shared with a concourse in the next segment; add it once
			if not (dir > 0 and L.concourseActive[seg + 1]) then
				layout.addLane(cs, { { xm, yEnd, top }, { c, yEnd, top }, { xp, yEnd, top } }, LANE_WIDTH, false, T)
			end
			layout.addLane(cs, { { c, yEnd, top }, { c, dir * hw, CZ } }, LANE_WIDTH, false, T)
			if gatesMode == "platforms" then
				addModelTo(cs.models, GATE_MODEL, T, transf.transl(vec3.new(c, dir * gateY, CZ)), tag)
			end
			addModelTo(cs.models, FLOOR_DECK_MODEL, T,
				beamTransf({ c, yEnd, top }, { c, dir * hw, CZ }, RAMP_WIDTH, RAMP_DEPTH_SCALE), tag)
		end
	end
	if gatesMode == "ends" then
		for _, gx in ipairs({ deckL + 1.5, deckR - 1.5 }) do
			addModelTo(cs.models, GATE_MODEL, T, transf.rotZTransl(math.rad(90), vec3.new(gx, 0, CZ)), tag)
		end
	end

	-- skin: roof slab over the 2F concourse
	if cfg.roof then
		local rh = cfg.roof.height or 4.5
		addModelTo(cs.models, FLOOR_DECK_MODEL, T,
			beamTransf({ deckL, 0, CZ + rh }, { deckR, 0, CZ + rh }, hw * 2, cfg.roof.depthScale or 0.6), tag)
	end

	-- skin: glass curtain walls along both long edges (skipping platform ramp openings) & end flanks
	if cfg.walls then
		local wl = cfg.walls
		local wh = wl.height or (cfg.roof and cfg.roof.height) or 4.5
		local wallParts = wl.models and skinParts(wl) or { { id = CONCOURSE_WALL_MODEL, transf = transf.identity() } }
		local spans = concourseShopSpans(deckL + 0.2, deckR - 0.2, platformXs, wl.clearance or 2.4, wl.minLen or 1.5)
		local bayTarget = wl.bayLen or 6.0
		for _, part in ipairs(wallParts) do
			for _, sp in ipairs(spans) do
				local total = sp[2] - sp[1]
				local nb = math.max(1, math.floor(total / bayTarget + 0.5))
				local bl = total / nb
				for k = 0, nb - 1 do
					local x0 = sp[1] + k * bl
					for _, sy in ipairs({ -1, 1 }) do
						local yw = sy * (hw - 0.12)
						local S = { bl, 0, 0, 0, 0, 1, 0, 0, 0, 0, wh, 0, x0, yw, CZ, 1 }
						addModelTo(cs.models, part.id, T, mul16(S, part.transf), tag)
					end
				end
			end
			-- end flank walls at deckL and deckR, leaving the central +-2 m entrance doorway open
			local flank = hw - 2.0
			if flank > 0.8 then
				for _, xEnd in ipairs({ deckL + 0.12, deckR - 0.12 }) do
					for _, yStart in ipairs({ -hw, 2.0 }) do
						local S = { 0, flank, 0, 0, -1, 0, 0, 0, 0, 0, wh, 0, xEnd, yStart, CZ, 1 }
						addModelTo(cs.models, part.id, T, mul16(S, part.transf), tag)
					end
				end
			end
		end
	end

	-- skin: structural wall columns along both long edges (skipping platform ramp openings)
	if cfg.pillars then
		local ph = cfg.pillars.height or (cfg.roof and cfg.roof.height) or 4.5
		local pw = (cfg.pillars.width or 0.45) / 2
		local step = cfg.pillars.step or 10
		local clear = cfg.pillars.clearance or 2.2
		local function clearOfRamps(x)
			for _, c in ipairs(platformXs) do
				if math.abs(x - c) < clear then return false end
			end
			return true
		end
		local span = deckR - deckL
		local n = math.max(1, math.floor(span / step + 0.5))
		for i = 0, n do
			local x = deckL + pw + (span - 2 * pw) * (i / n)
			if clearOfRamps(x) then
				for _, sy in ipairs({ -1, 1 }) do
					local yc = sy * (hw - pw)
					addColumn(cs, T, x - pw, x + pw, yc - pw, yc + pw, CZ, CZ + ph, tag)
				end
			end
		end
	end

	-- skin: over-track commercial shop units flanking the central walkway (Shinagawa / ecute style)
	if cfg.shops then
		local sh = cfg.shops
		local d = sh.depth or 3.2
		local hgt = sh.height or 3.6
		local spans = concourseShopSpans(deckL + 0.5, deckR - 0.5, platformXs, sh.clearance or 2.6, sh.minLen or 3.0)
		for _, part in ipairs(skinParts(sh)) do
			for _, sp in ipairs(spans) do
				local len = sp[2] - sp[1]
				for _, y0 in ipairs({ -hw, hw - d }) do
					local S = { len, 0, 0, 0, 0, d, 0, 0, 0, 0, hgt, 0, sp[1], y0, CZ, 1 }
					addModelTo(cs.models, part.id, T, mul16(S, part.transf), tag)
				end
			end
		end
	end

	if cfg.hallModels then
		local C = transf.mul(T, transf.transl(vec3.new((deckL + deckR) / 2, 0, CZ)))
		for _, m in ipairs(cfg.hallModels) do
			local id, t = buildingModelTransf(m)
			addModelTo(cs.models, id, C, t, tag)
		end
	end

	-- collider for the 2F concourse deck/hall so trees don't poke through it
	local concH = (cfg.roof and cfg.roof.height) or 4.5
	table.insert(cs.colliders, {
		type = "BOX",
		transf = transf.mul(T, transf.transl(vec3.new((deckL + deckR) / 2, 0, CZ + concH / 2))),
		params = { halfExtents = { (deckR - deckL) / 2, hw, concH / 2 + 1 } },
	})

	-- outer sides: into the station building, or a compact parallel exit stair to street level
	for _, side in ipairs({ layout.SIDE.MINUS_X, layout.SIDE.PLUS_X }) do
		local dir = (side == layout.SIDE.MINUS_X) and -1 or 1
		local xDeck = (dir < 0) and deckL or deckR
		local xRow = (dir < 0) and xL or xR
		if hasBuilding[side] then
			-- building concourse node sits 8 m outside the row edge at ground level
			layout.addLane(cs, { { xDeck, 0, CZ }, { front[side] - dir * BUILDING_HALL_Y, 0, 0 } }, LANE_WIDTH, false, T)
		else
			if cfg.exits ~= false then
				pier(xDeck - dir * 1.5)
				local xStair = xDeck + dir * 2.5
				local xEdge = xDeck + dir * 4.5
				-- landing out to the side stair, then descend parallel to the tracks (y = 0..16, stays within +-20)
				layout.addLane(cs, { { xDeck, 0, CZ }, { xStair, 0, CZ }, { xStair, EXIT_RUN, 0 }, { xEdge, EXIT_RUN, 0 } },
					LANE_WIDTH, false, T)
				addModelTo(cs.models, FLOOR_DECK_MODEL, T,
					beamTransf({ xDeck, 0, CZ }, { xDeck + dir * 4.0, 0, CZ }, RAMP_WIDTH + 1, RAMP_DEPTH_SCALE), tag)
				addModelTo(cs.models, FLOOR_DECK_MODEL, T,
					beamTransf({ xStair, 0, CZ }, { xStair, EXIT_RUN, 0 }, RAMP_WIDTH, RAMP_DEPTH_SCALE), tag)
				if cfg.roof then
					local ch = 3.4
					addModelTo(cs.models, FLOOR_DECK_MODEL, T,
						beamTransf({ xStair, 0, CZ + ch }, { xStair, EXIT_RUN, ch }, RAMP_WIDTH + 0.6, 0.35), tag)
				end
				layout.addLane(cs, { { xEdge, EXIT_RUN - 3, 0 }, { xEdge, EXIT_RUN, 0 }, { xEdge, EXIT_RUN + 3, 0 } },
					LANE_WIDTH, true, T)
				-- single rectangle covering both the overhang and the full exit stair run (avoids L-shaped terrain pits)
				local x0, x1 = math.min(xRow, xEdge), math.max(xRow, xEdge)
				addBox(cs, T, x0, -hw, x1, EXIT_RUN + 3, CZ / 2, "EQUAL", layout.GROUND_MODES_PLATFORM, CZ / 2)
			else
				-- clear trees and pave under the outer concourse overhang
				local ox0, ox1 = math.min(xDeck, xRow), math.max(xDeck, xRow)
				if ox1 - ox0 > 0.01 then
					addBox(cs, T, ox0, -hw, ox1, hw, CZ / 2, "EQUAL", layout.GROUND_MODES_PLATFORM, CZ / 2)
				end
			end
		end
	end
end

local function updateConcourse(captureParams, result, transform, tag, slotId, addModel, constrParams)
	if result.jpst.layout.ignored[slotId] then return end
	local _, _, _, seg = layout.decode(slotId)
	result.jpst.concourseBuilt = result.jpst.concourseBuilt or {}
	result.jpst.concourseBuilt[seg] = true
	buildConcourse(captureParams, result, seg, tag)
end

-- Station building under the viaduct (高架下駅舎) -------------------------------------
-- One module per segment at ground level under its elevated rows (綱島・大倉山 style: ticket hall between
-- the viaduct columns). The ground lanes under the viaduct come from the elevated cells (cross lane at
-- y=0); this module adds a public street exit on every outer side of the station that has no building,
-- so an elevated station works without a side building. The look comes from params (skins):
--   columns = { models = { { id, transf }, ... }, ys = { ... }, minGap }: a column (its models relative to
--             the column foot) at every ys (segment-local Y) on both outer edges of each elevated block and
--             on inner row boundaries at least minGap apart;
--   beams = { models = { { id, transf }, ... }, ys }: a transverse beam per ys across each elevated block;
--             its models span X 0..1 (stretched to the block width) and hang from the deck bottom (z = 0);
--   exits = false: no street exits at all (no lane, paving or exitModels), e.g. for a walled hall;
--   exitModels = models at every street exit, building frame: origin at the row edge (segment centre),
--             +X along the tracks, -Y out of the station;
--   hallModels = models per elevated block, relative to its centre (station X, segment-local Y);
--   shops = { models = { { id, transf }, ... }, depth, height, ranges = { { y0, y1 }, ... } }: shop units along
--             both long edges of each elevated block, one per range (segment-local Y); the models span the
--             unit cube X 0..1 (across the edge), Y 0..1 (along it), Z 0..1 and are scaled to depth x length x
--             height, standing on the ground.

local UNDER_EXIT_RUN = 4 -- paved exit outside the row edge; its far end is the linkable street lane
local UNDER_COLUMN_INSET = 0.5

local function underBlockEdges(L, b)
	return layout.centre(L, b.first) - layout.width(L, b.first) / 2, layout.centre(L, b.last) + layout.width(L, b.last) / 2
end

local function updateUnderViaduct(captureParams, result, transform, tag, slotId, addModel, constrParams)
	local L = result.jpst.layout
	if L.ignored[slotId] or not L.underViaducts then return end
	local _, _, _, seg = layout.decode(slotId)
	if L.underViaducts[seg] ~= slotId then return end
	local cs = result.cargoStation
	local cfg = captureParams or {}
	local s = L.segs[seg]
	local T = transf.transl(vec3.new(0, layout.segY(seg), 0))

	for _, b in ipairs(layout.elevatedBlocks(L, seg)) do
		local x0, x1 = underBlockEdges(L, b)
		local deckBottom = layout.levelZ(b.level) - DECK_DEPTH
		local colScaleZ = deckBottom / (EZ - DECK_DEPTH)

		local col = cfg.columns
		local ys = (col and col.ys) or layout.VIADUCT_FRAME_YS
		if col then
			local xs = layout.viaductColumnXs(L, b, UNDER_COLUMN_INSET, col.minGap or 6)
			for _, part in ipairs(skinParts(col)) do
				for _, x in ipairs(xs) do
					for _, y in ipairs(ys) do
						local P = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, colScaleZ, 0, x, y, 0, 1 }
						addModelTo(cs.models, part.id, T, mul16(P, part.transf), tag)
					end
				end
			end
		end
		local beams = cfg.beams
		if beams then
			for _, part in ipairs(skinParts(beams)) do
				for _, y in ipairs(beams.ys or ys) do
					local S = { x1 - x0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x0, y, deckBottom, 1 }
					addModelTo(cs.models, part.id, T, mul16(S, part.transf), tag)
				end
				-- longitudinal girders along both outer column lines (connecting the rigid-frame columns)
				if beams.longitudinal ~= false then
					for _, x in ipairs({ x0 + UNDER_COLUMN_INSET, x1 - UNDER_COLUMN_INSET }) do
						local Lbeam = { 0, 40, 0, 0, -1, 0, 0, 0, 0, 0, 1, 0, x, -20, deckBottom, 1 }
						addModelTo(cs.models, part.id, T, mul16(Lbeam, part.transf), tag)
					end
				end
			end
		end

		local shops = cfg.shops
		if shops then
			local hgt = shops.height or 3.5
			local wings
			if shops.fullWidth then
				local inset = shops.inset or 0.65
				local innerW = (x1 - x0) - 2 * inset
				local aw = shops.arcadeWidth
				if aw and innerW >= (shops.arcadeMinWidth or 14) then
					-- wide multi-track viaduct: two deep shop wings flanking a central arcade corridor
					local wd = (innerW - aw) / 2
					wings = { { x0 + inset, wd }, { (x0 + x1 + aw) / 2, wd } }
				else
					-- single/narrow viaduct: full-width shop tucked cleanly inside the outer columns
					wings = { { x0 + inset, math.max(1.5, innerW) } }
				end
			else
				local d = shops.depth or 2.5
				wings = { { x0, d }, { x1 - d, d } }
			end
			for _, part in ipairs(skinParts(shops)) do
				for _, wg in ipairs(wings) do
					local xa, d = wg[1], wg[2]
					for _, r in ipairs(shops.ranges or {}) do
						local S = { d, 0, 0, 0, 0, r[2] - r[1], 0, 0, 0, 0, hgt, 0, xa, r[1], 0, 1 }
						addModelTo(cs.models, part.id, T, mul16(S, part.transf), tag)
					end
				end
			end
		end

		local C = transf.mul(T, transf.transl(vec3.new((x0 + x1) / 2, 0, 0)))
		for _, m in ipairs(cfg.hallModels or {}) do
			local id, t = buildingModelTransf(m)
			addModelTo(cs.models, id, C, t, tag)
		end

		-- public exits on the outer sides of the station without a building
		for _, side in ipairs({ layout.SIDE.MINUS_X, layout.SIDE.PLUS_X }) do
			local outer = (side == layout.SIDE.MINUS_X) and b.first == s.minRow or (side == layout.SIDE.PLUS_X and b.last == s.maxRow)
			if outer and cfg.exits ~= false and not L.buildingAt[side][seg] then
				local dir = (side == layout.SIDE.MINUS_X) and -1 or 1
				local xEdge = (dir < 0) and x0 or x1
				local xFoot = xEdge + dir * UNDER_EXIT_RUN
				layout.addLane(cs, { { xEdge, 0, 0 }, { xFoot, 0, 0 } }, LANE_WIDTH, false, T)
				layout.addLane(cs, { { xFoot, -8, 0 }, { xFoot, 0, 0 }, { xFoot, 8, 0 } }, LANE_WIDTH, true, T)
				addBox(cs, T, math.min(xEdge, xFoot), -8, math.max(xEdge, xFoot), 8, nil, "EQUAL", layout.GROUND_MODES_PLATFORM)
				local E = transf.mul(T, transf.rotZTransl(math.rad(dir < 0 and -90 or 90), vec3.new(xEdge, 0, 0)))
				for _, m in ipairs(cfg.exitModels or {}) do
					local id, t = buildingModelTransf(m)
					addModelTo(cs.models, id, E, t, tag)
				end
			end
		end
	end
end

local function getModelsUnderViaduct(captureParams, params)
	local res = {}
	for _, key in ipairs({ "hallModels", "exitModels" }) do
		for _, m in ipairs((captureParams or {})[key] or {}) do
			local id, t = buildingModelTransf(m)
			table.insert(res, { id = id, transf = t })
		end
	end
	return res
end

-- Forecourt (駅前) -------------------------------------------------------------
-- Functional part of every forecourt module: ground, terrain and a walkable lane grid; the look comes from
-- the module params so other mods can add plazas by shipping only a module file (see README "駅前").
-- Local frame: origin at the centre of the covered w x h cells (40 m each), +X along the tracks, +Y towards
-- the station. The module spans x = -w*20..w*20, y = -h*20..h*20.
-- params: ground = { modes } (groundFaces modes, default paving), terrain = "EQUAL" | "LESS" | ...,
--         cellModels = models placed in every cell relative to the cell centre (same forms as buildings),
--         models = models placed once relative to the module centre,
--         lanes = "cross" (default, both directions) | "along" (一の字 along the tracks, x) |
--                 "through" (一の字 towards the station, y) | "none".
-- Lanes: a linkable grid through the cell centres, with nodes on the cell edges so neighbouring forecourt
-- modules connect; modules in the first row also connect to the street lane of the building behind them.

local FORECOURT_GROUND = {
	{ type = "FILL", key = "::/buildings/shared/building_paving_fill.gtex" },
	{ type = "STROKE_OUTER", key = "::/infrastructure/street/shared/street_border.gtex" },
}

local function forecourtCells(w, h)
	local C = layout.FORECOURT_CELL
	local xs, ys = {}, {}
	for i = 0, w - 1 do xs[#xs + 1] = -w * C / 2 + C / 2 + i * C end
	for j = 0, h - 1 do ys[#ys + 1] = -h * C / 2 + C / 2 + j * C end
	return xs, ys
end

local function updateForecourt(captureParams, result, transform, tag, slotId, addModel, constrParams)
	local J = result.jpst
	local L = J.layout
	local f = L.forecourts[slotId]
	if L.ignored[slotId] or not f or f.level ~= layout.LEVEL.GROUND then return end
	local cs = result.cargoStation
	local cfg = captureParams or {}
	local C = layout.FORECOURT_CELL
	local w, h = f.w, f.h
	local hx, hy = w * C / 2, h * C / 2
	transform = layout.forecourtTransf(L, f.side, f.seg, f.d, w, h, f.level)
	local modes = cfg.ground or FORECOURT_GROUND
	local align = cfg.terrain or "EQUAL"

	addBox(cs, transform, -hx, -hy, hx, hy, nil, align, modes)

	local xs, ys = forecourtCells(w, h)
	for _, x in ipairs(xs) do
		for _, y in ipairs(ys) do
			for _, m in ipairs(cfg.cellModels or {}) do
				local id, t = buildingModelTransf(m)
				addModelTo(cs.models, id, transform, transf.mul(transf.transl(vec3.new(x, y, 0)), t), tag)
			end
		end
	end
	for _, m in ipairs(cfg.models or {}) do
		local id, t = buildingModelTransf(m)
		addModelTo(cs.models, id, transform, t, tag)
	end

	-- lane grid: one lane per cell row (along X) and per cell column (along Y), edge to edge
	local pattern = cfg.lanes or "cross"
	local alongX = pattern == "cross" or pattern == "along"
	local alongY = pattern == "cross" or pattern == "through"
	if alongX then for _, y in ipairs(ys) do
		local pts = { { -hx, y, 0 } }
		for _, x in ipairs(xs) do pts[#pts + 1] = { x, y, 0 } end
		pts[#pts + 1] = { hx, y, 0 }
		layout.addLane(cs, pts, LANE_WIDTH, true, transform)
	end end
	for s = f.seg, f.seg + w - 1 do
		local x = layout.forecourtColumnX(f.side, f.seg, w, s)
		if alongY then
			local pts = { { x, -hy, 0 } }
			for _, y in ipairs(ys) do pts[#pts + 1] = { x, y, 0 } end
			pts[#pts + 1] = { x, hy, 0 }
			layout.addLane(cs, pts, LANE_WIDTH, true, transform)
		end
		if f.d == 0 and L.buildingAt[f.side][s] then
			-- bridge the gap to a shallower building and reach its street lane (3 m inside its back)
			local gap = layout.forecourtGap(L, f.side, s)
			if gap > 0.01 then
				addBox(cs, transform, x - C / 2, hy, x + C / 2, hy + gap, nil, align, modes)
			end
			if alongY then
				layout.addLane(cs, { { x, hy, 0 }, { x, hy + gap + 3, 0 } }, LANE_WIDTH, false, transform)
			end
		end
	end
end

-- Bus rotary (バスロータリー) ------------------------------------------------------------
-- A 1F forecourt module (same slots / grid as the plazas) with a bus loop and one bus stop terminal per
-- cell column along the station side. Functional part: street stub at the outer edge (centre, snaps to a
-- road), one-lane bus loop (lanes, like the vanilla street station), stop lanes + sidewalk terminals, and a
-- linkable sidewalk that reaches the building street lane (row 0), the plaza grid of neighbouring modules
-- (side edges, through the cell-centre rows) and the next module towards the station (row > 0).
-- Local frame as forecourt (+Y towards the station). Buses run counter-clockwise seen from above:
-- in at x = +2.5, along the stops towards -X, out at x = -2.5.
-- params: ground / sidewalkGround / islandGround = groundFaces modes, terrain = "EQUAL" | ...,
--         streetTemplate = street template of the stub (default entrance_new),
--         stopModels = models per terminal, relative to (terminal centre x, kerb y), +Y = into the sidewalk,
--         models = models relative to the module centre.

local ROTARY_GROUND = {
	{ type = "FILL", key = "::/infrastructure/street/shared/street_fill.gtex" },
	{ type = "STROKE_OUTER", key = "::/infrastructure/street/shared/street_border.gtex" },
}
local ROTARY_SIDEWALK = {
	{ type = "FILL", key = "::/infrastructure/street/shared/street_sidewalk_fill.gtex" },
}
local ROTARY_ISLAND = {
	{ type = "FILL", key = "::/terrain/materials/grass_cutted_01/grass_cutted_01.gtex" },
	{ type = "STROKE_OUTER", key = "::/infrastructure/street/shared/street_border.gtex" },
}
local BUS_MODES = { "BUS" }
local BUS_LANE_WIDTH = 3
local function lpt(t, x, y, z)
	return { t[1] * x + t[5] * y + t[9] * z + t[13], t[2] * x + t[6] * y + t[10] * z + t[14],
		t[3] * x + t[7] * y + t[11] * z + t[15] }
end
local function ldir(t, x, y, z)
	return { t[1] * x + t[5] * y + t[9] * z, t[2] * x + t[6] * y + t[10] * z, t[3] * x + t[7] * y + t[11] * z }
end

local ROTARY_ASPHALT_MODEL = "jpst_station::/stations/jpst/perron/jpst_rotary_asphalt.mdl"
local ROTARY_SIDEWALK_MODEL = "jpst_station::/stations/jpst/perron/jpst_rotary_sidewalk.mdl"
local ROTARY_PLANTER_MODEL = "jpst_station::/stations/jpst/perron/jpst_rotary_planter.mdl"
local ROTARY_MARKING_MODEL = "jpst_station::/stations/jpst/perron/jpst_rotary_marking.mdl"

local function addRotaryRect(cs, transform, mdl, x0, y0, x1, y1, tag)
	if x1 <= x0 + 0.01 or y1 <= y0 + 0.01 then return end
	addModelTo(cs.models, mdl, transform, { x1 - x0, 0, 0, 0, 0, y1 - y0, 0, 0, 0, 0, 1, 0, x0, y0, 0, 1 }, tag)
end

local function updateBusRotary(captureParams, result, transform, tag, slotId, addModel, constrParams)
	local J = result.jpst
	local L = J.layout
	local f = L.forecourts[slotId]
	if L.ignored[slotId] or not f or f.level ~= layout.LEVEL.GROUND then return end
	local cs = result.cargoStation
	local cfg = captureParams or {}
	local w, h = f.w, f.h
	local g = layout.rotaryGeometry(w, h, cfg.entrySide)
	local hx, hy = g.hx, g.hy
	transform = layout.forecourtTransf(L, f.side, f.seg, f.d, w, h)
	local align = cfg.terrain or "EQUAL"
	local sidewalk = cfg.sidewalkGround or ROTARY_SIDEWALK

	-- Extend street stub 12 m outside the module edge (20 m total) when no forecourt module blocks that side
	local stubExt = layout.ROTARY.STUB_EXT
	if g.entryAxis == "x" then
		local plus = f.side == layout.SIDE.PLUS_X
		local adjSeg = ((g.entryDir > 0) == plus) and (f.seg + w) or (f.seg - 1)
		for dd = f.d, f.d + h - 1 do
			if L.forecourtAt[f.side][dd] and L.forecourtAt[f.side][dd][adjSeg] then
				stubExt = 0
				break
			end
		end
	else
		if f.d + h < layout.FORECOURT_ROWS then
			local rowBehind = L.forecourtAt[f.side][f.d + h]
			if rowBehind then
				for s = f.seg, f.seg + w - 1 do
					if rowBehind[s] then stubExt = 0 break end
				end
			end
		end
	end
	local stubY = -hy - stubExt
	local stubOutX = (g.entryAxis == "x") and (g.entryDir * (hx + stubExt)) or 0

	addBox(cs, transform, -hx, -hy, hx, g.kerbY, 4, align, cfg.ground or ROTARY_GROUND, 2)
	addBox(cs, transform, -hx, g.kerbY, hx, hy, 4, align, sidewalk, 2)
	if stubExt > 0 then
		if g.entryAxis == "x" then
			addBox(cs, transform, math.min(stubOutX, g.entryDir * hx), g.sideStubY - 6,
				math.max(stubOutX, g.entryDir * hx), g.sideStubY + 6, 4, align, nil, 2)
		else
			addBox(cs, transform, g.entryX - 6, stubY, g.entryX + 6, -hy, 4, align, nil, 2)
		end
	end
	for _, r in ipairs(g.rows) do
		if r.isIsland then
			addBox(cs, transform, -g.stopX, r.kerbY, g.stopX, r.topY, nil, align, sidewalk)
		end
	end
	local is = g.island
	if is[3] > is[1] and is[4] > is[2] then
		addBox(cs, transform, is[1], is[2], is[3], is[4], nil, align, cfg.islandGround or ROTARY_ISLAND)
	end

	-- 3D Japanese rotary surfaces: dark asphalt, raised tiled sidewalks/islands, planter & crisp white road markings
	if cfg.surfaces ~= false then
		addRotaryRect(cs, transform, ROTARY_ASPHALT_MODEL, -hx, -hy, hx, g.kerbY, tag)
		addRotaryRect(cs, transform, ROTARY_SIDEWALK_MODEL, -hx, g.kerbY, hx, hy, tag)
		-- raised perimeter sidewalks along the left/right edges (leaving an opening where a side street stub exits)
		local function addSideWalkway(x0, x1, hasStub)
			if hasStub then
				addRotaryRect(cs, transform, ROTARY_SIDEWALK_MODEL, x0, -hy, x1, g.sideStubY - 5.5, tag)
				addRotaryRect(cs, transform, ROTARY_SIDEWALK_MODEL, x0, g.sideStubY + 5.5, x1, g.kerbY, tag)
			else
				addRotaryRect(cs, transform, ROTARY_SIDEWALK_MODEL, x0, -hy, x1, g.kerbY, tag)
			end
		end
		addSideWalkway(-hx, -hx + 2.0, g.entryAxis == "x" and g.entryDir < 0)
		addSideWalkway(hx - 2.0, hx, g.entryAxis == "x" and g.entryDir > 0)
		for _, r in ipairs(g.rows) do
			if r.isIsland then
				addRotaryRect(cs, transform, ROTARY_SIDEWALK_MODEL, -g.stopX, r.kerbY, g.stopX, r.topY, tag)
			end
		end
		if is[3] > is[1] and is[4] > is[2] then
			addRotaryRect(cs, transform, ROTARY_PLANTER_MODEL, is[1], is[2], is[3], is[4], tag)
		end
		-- outer road edge lines (skipping side stub opening)
		if not (g.entryAxis == "x" and g.entryDir < 0) then
			addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, -hx + 2.3, -hy + 0.4, -hx + 2.5, g.kerbY - 0.3, tag)
		end
		if not (g.entryAxis == "x" and g.entryDir > 0) then
			addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, hx - 2.5, -hy + 0.4, hx - 2.3, g.kerbY - 0.3, tag)
		end
		-- bus stop bay boxes & dashed bypass-lane dividers
		for _, r in ipairs(g.rows) do
			for _, st in ipairs(r.stops) do
				local bx0, bx1 = st[2] + 3.5, st[1] - 3.5
				if bx1 - bx0 > 4 then
					addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, bx0, r.kerbY - 3.6, bx1, r.kerbY - 3.4, tag)
					addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, bx0, r.kerbY - 3.6, bx0 + 0.2, r.kerbY - 0.3, tag)
					addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, bx1 - 0.2, r.kerbY - 3.6, bx1, r.kerbY - 0.3, tag)
				end
			end
			if r.useBypass then
				local dy = (r.stopY + r.passY) / 2
				local x = -g.stopX + 2
				while x < g.stopX - 4 do
					addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, x, dy - 0.1, x + 2.8, dy + 0.1, tag)
					x = x + 5.6
				end
			end
		end
		-- zebra crosswalks (横断歩道) between boarding rows for multi-island bus pools
		if #g.rows >= 2 then
			local cy0, cy1 = g.rows[2].topY + 0.8, g.rows[1].kerbY - 0.8
			for s = f.seg, f.seg + w - 1 do
				local cx = layout.forecourtColumnX(f.side, f.seg, w, s)
				local y = cy0
				while y + 0.45 <= cy1 do
					addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, cx - 1.8, y, cx + 1.8, y + 0.45, tag)
					y = y + 0.95
				end
			end
		end
		-- exit stop line (停止線) & entry/exit centre divider
		if g.entryAxis == "x" then
			local sy = g.sideStubY
			if g.entryDir < 0 then
				addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, g.sideStubInX + 0.4, sy + 0.4, g.sideStubInX + 0.85, sy + 4.4, tag)
				addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, g.sideStubInX - 0.5, sy - 0.12, g.sideStubInX + 2.5, sy + 0.12, tag)
			else
				addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, g.sideStubInX - 0.85, sy - 4.4, g.sideStubInX - 0.4, sy - 0.4, tag)
				addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, g.sideStubInX - 2.5, sy - 0.12, g.sideStubInX + 0.5, sy + 0.12, tag)
			end
		else
			addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, g.entryX - 4.4, g.entryY + 0.4, g.entryX - 0.4, g.entryY + 0.85, tag)
			addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, g.entryX - 0.12, g.entryY - 0.5, g.entryX + 0.12, g.entryY + 2.5, tag)
		end
	end

	for _, r in ipairs(g.rows) do
		for _, st in ipairs(r.stops) do
			local cx = (st[1] + st[2]) / 2
			for _, m in ipairs(cfg.stopModels or {}) do
				local id, t = buildingModelTransf(m)
				addModelTo(cs.models, id, transform, transf.mul(transf.transl(vec3.new(cx, r.kerbY, 0.18)), t), tag)
			end
		end
	end
	for _, m in ipairs(cfg.models or {}) do
		local id, t = buildingModelTransf(m)
		addModelTo(cs.models, id, transform, transf.mul(transf.transl(vec3.new(0, 0, 0.35)), t), tag)
	end

	-- street stub: outer node snaps to a road; its two driving lanes meet the loop
	J.streets = J.streets or {}
	local streetParams = {
		type = cfg.streetTemplate or "::/infrastructure/street/constructions/entrance_new.street_template",
		tramTrackType = "NO",
	}
	if g.entryAxis == "x" then
		local tng = ldir(transform, g.sideStubInX - stubOutX, 0, 0)
		table.insert(J.streets, {
			type = "STREET",
			params = streetParams,
			edges = { { lpt(transform, stubOutX, g.sideStubY, 0), tng }, { lpt(transform, g.sideStubInX, g.sideStubY, 0), tng } },
			snapNodes = { 0 },
		})
	else
		local tng = ldir(transform, 0, g.entryY - stubY, 0)
		table.insert(J.streets, {
			type = "STREET",
			params = streetParams,
			edges = { { lpt(transform, g.entryX, stubY, 0), tng }, { lpt(transform, g.entryX, g.entryY, 0), tng } },
			snapNodes = { 0 },
		})
	end

	-- bus loop (CCW for right-hand traffic)
	layout.addCurveLane(cs, g.inbound, BUS_LANE_WIDTH, BUS_MODES, g.inStartDir, g.inEndDir, transform)
	layout.addCurveLane(cs, g.outbound, BUS_LANE_WIDTH, BUS_MODES, g.outStartDir, g.outEndDir, transform)
	if #g.rows >= 2 then
		local rLast = g.rows[#g.rows]
		for idx, r in ipairs(g.rows) do
			if idx == #g.rows then
				layout.addCurveLane(cs, { { g.distX, r.laneY, 0 }, { g.stopX, r.laneY, 0 } },
					BUS_LANE_WIDTH, BUS_MODES, { -1, 0, 0 }, { -1, 0, 0 }, transform)
				layout.addCurveLane(cs, { { -g.stopX, r.laneY, 0 }, { -g.distX, r.laneY, 0 } },
					BUS_LANE_WIDTH, BUS_MODES, { -1, 0, 0 }, { -1, 0, 0 }, transform)
			else
				local midY = (rLast.laneY + r.laneY) / 2
				layout.addCurveLane(cs, { { g.distX, rLast.laneY, 0 }, { g.distX, midY, 0 }, { g.stopX, r.laneY, 0 } },
					BUS_LANE_WIDTH, BUS_MODES, { 0, 1, 0 }, { -1, 0, 0 }, transform)
				layout.addCurveLane(cs, { { -g.stopX, r.laneY, 0 }, { -g.distX, midY, 0 }, { -g.distX, rLast.laneY, 0 } },
					BUS_LANE_WIDTH, BUS_MODES, { -1, 0, 0 }, { 0, -1, 0 }, transform)
			end
		end
	end

	-- sidewalk along each boarding row: nodes at stop ends, stop centres and column connectors
	local cols = {}
	for s = f.seg, f.seg + w - 1 do cols[#cols + 1] = layout.forecourtColumnX(f.side, f.seg, w, s) end
	local function walkPoints(x1, x0, wy)
		local xs = { x1, x0, (x1 + x0) / 2 }
		for _, x in ipairs(cols) do if x < x1 - 0.01 and x > x0 + 0.01 then xs[#xs + 1] = x end end
		table.sort(xs, function(a, b) return a > b end)
		local pts, last = {}, nil
		for _, x in ipairs(xs) do
			if not last or math.abs(x - last) > 0.01 then pts[#pts + 1] = { x, wy, 0 } end
			last = x
		end
		return pts
	end
	J.busStops = J.busStops or {}
	for _, r in ipairs(g.rows) do
		if r.useBypass then
			local bpts = { { r.stops[1][1], r.passY, 0 } }
			for _, st in ipairs(r.stops) do bpts[#bpts + 1] = { st[2], r.passY, 0 } end
			layout.addCurveLane(cs, bpts, BUS_LANE_WIDTH, BUS_MODES, { -1, 0, 0 }, { -1, 0, 0 }, transform)
		end
		for _, st in ipairs(r.stops) do
			local mid = (st[1] + st[2]) / 2
			local vl, stopLen
			if r.useBypass then
				local sx1, sx0 = st[1] - g.taper, st[2] + g.taper
				layout.addCurveLane(cs, { { st[1], r.passY, 0 }, { sx1, r.stopY, 0 } },
					BUS_LANE_WIDTH, BUS_MODES, { -1, 0, 0 }, { -1, 0, 0 }, transform)
				vl = layout.addCurveLane(cs, { { sx1, r.stopY, 0 }, { mid, r.stopY, 0 }, { sx0, r.stopY, 0 } },
					BUS_LANE_WIDTH, BUS_MODES, { -1, 0, 0 }, { -1, 0, 0 }, transform)
				layout.addCurveLane(cs, { { sx0, r.stopY, 0 }, { st[2], r.passY, 0 } },
					BUS_LANE_WIDTH, BUS_MODES, { -1, 0, 0 }, { -1, 0, 0 }, transform)
				stopLen = sx1 - sx0
			else
				vl = layout.addCurveLane(cs, { { st[1], r.stopY, 0 }, { mid, r.stopY, 0 }, { st[2], r.stopY, 0 } },
					BUS_LANE_WIDTH, BUS_MODES, { -1, 0, 0 }, { -1, 0, 0 }, transform)
				stopLen = st[1] - st[2]
			end
			local pts = walkPoints(st[1], st[2], r.walkY)
			local pl = layout.addLane(cs, pts, LANE_WIDTH, false, transform)
			local personEdges, personNodes = {}, {}
			for e = 0, #pts - 2 do
				personEdges[#personEdges + 1] = { pl, e }
				personNodes[#personNodes + 1] = { pl, 2 * e }
			end
			personNodes[#personNodes + 1] = { pl, 2 * (#pts - 2) + 1 }
			table.insert(J.busStops, {
				personEdges = personEdges,
				personNodes = personNodes,
				vehicleNode = { vl, 2 },
				vehicleEdges = { { vl, 0 }, { vl, 1 } },
				length = stopLen,
			})
		end
	end

	-- sidewalk ends to the side edges (1 m inset so adjacent rotaries / bus bays never share a border edge),
	-- with short 1 m connectors out to +-hx at each boarding row and cell-centre row
	local C = layout.FORECOURT_CELL
	for _, sx in ipairs({ 1, -1 }) do
		local ex = sx * (hx - 1)
		local ys = { -hy }
		for _, r in ipairs(g.rows) do ys[#ys + 1] = r.walkY end
		for j = 0, h - 1 do ys[#ys + 1] = -hy + C / 2 + j * C end
		table.sort(ys, function(a, b) return a > b end)
		local edge, lastY = {}, nil
		for _, y in ipairs(ys) do
			if not lastY or math.abs(y - lastY) > 0.01 then edge[#edge + 1] = { ex, y, 0 } end
			lastY = y
		end
		layout.addLane(cs, edge, LANE_WIDTH, true, transform)
		for j = 0, h - 1 do
			local y = -hy + C / 2 + j * C
			layout.addLane(cs, { { ex, y, 0 }, { sx * hx, y, 0 } }, LANE_WIDTH, true, transform)
		end
		for _, r in ipairs(g.rows) do
			local inner = { { sx * g.stopX, r.walkY, 0 } }
			for _, x in ipairs(cols) do
				if sx * x > g.stopX + 0.01 and sx * x < hx - 1.01 then inner[#inner + 1] = { x, r.walkY, 0 } end
			end
			inner[#inner + 1] = { ex, r.walkY, 0 }
			inner[#inner + 1] = { sx * hx, r.walkY, 0 }
			table.sort(inner, function(a, b) return sx * a[1] < sx * b[1] end)
			layout.addLane(cs, inner, LANE_WIDTH, true, transform)
		end
	end

	-- towards the station: crosswalks between boarding rows along each column, then to the building street lane
	for s = f.seg, f.seg + w - 1 do
		local x = layout.forecourtColumnX(f.side, f.seg, w, s)
		local cpts = {}
		for idx = #g.rows, 1, -1 do cpts[#cpts + 1] = { x, g.rows[idx].walkY, 0 } end
		cpts[#cpts + 1] = { x, hy, 0 }
		layout.addLane(cs, cpts, LANE_WIDTH, true, transform)
		if f.d == 0 and L.buildingAt[f.side][s] then
			local gap = layout.forecourtGap(L, f.side, s)
			if gap > 0.01 then
				addBox(cs, transform, x - C / 2, hy, x + C / 2, hy + gap, nil, align, sidewalk)
			end
			layout.addLane(cs, { { x, hy, 0 }, { x, hy + gap + 3, 0 } }, LANE_WIDTH, false, transform)
		end
	end
end

local function getModelsBusRotary(captureParams, params)
	local res = {}
	local cfg = captureParams or {}
	for _, list in ipairs({ cfg.stopModels or {}, cfg.models or {} }) do
		for _, m in ipairs(list) do
			local id, t = buildingModelTransf(m)
			table.insert(res, { id = id, transf = t })
		end
	end
	return res
end

-- Parallel bus bay (並行バス乗り場) -------------------------------------------------------
-- A 1F forecourt module like the rotary, but a one-way bus lane running straight along the station side:
-- buses enter from a street stub at the +X end, stop at one bus stop per cell column and leave through a
-- stub at the -X end (the road snaps at both outer edges). Same frame, params and sidewalk links as the
-- rotary (stopModels are relative to (terminal centre x, kerb y), buses head towards -X).

local BAY_STUB = 8

local function updateBusBay(captureParams, result, transform, tag, slotId, addModel, constrParams)
	local J = result.jpst
	local L = J.layout
	local f = L.forecourts[slotId]
	if L.ignored[slotId] or not f or f.level ~= layout.LEVEL.GROUND then return end
	local cs = result.cargoStation
	local cfg = captureParams or {}
	local R = layout.ROTARY
	local C = layout.FORECOURT_CELL
	local w, h = f.w, f.h
	local hx, hy = w * C / 2, h * C / 2
	local kerbY, stopY, walkY = hy - R.SIDEWALK, hy - R.STOP, hy - R.WALK
	local roadY = stopY - 2.5
	local stopX = hx - BAY_STUB
	transform = layout.forecourtTransf(L, f.side, f.seg, f.d, w, h, f.level)
	local align = cfg.terrain or "EQUAL"

	local outerY = roadY - 6.0
	local outerKerbY = roadY - 4.0
	addBox(cs, transform, -hx, outerY, hx, kerbY, 4, align, cfg.ground or ROTARY_GROUND, 2)
	addBox(cs, transform, -hx, kerbY, hx, hy, 4, align, cfg.sidewalkGround or ROTARY_SIDEWALK, 2)

	-- bus lane stops: cell column boundaries clipped to the straight, from +X to -X
	local stops = {}
	for i = w - 1, 0, -1 do
		local x1 = math.min(-hx + (i + 1) * C, stopX)
		local x0 = math.max(-hx + i * C, -stopX)
		if x1 - x0 > 1 then stops[#stops + 1] = { x1, x0 } end
	end
	if cfg.surfaces ~= false then
		addRotaryRect(cs, transform, ROTARY_ASPHALT_MODEL, -hx, outerKerbY, hx, kerbY, tag)
		addRotaryRect(cs, transform, ROTARY_SIDEWALK_MODEL, -hx, kerbY, hx, hy, tag)
		-- outer sidewalk along the street edge, flush with the street stubs (eliminates the bottom notch)
		addRotaryRect(cs, transform, ROTARY_SIDEWALK_MODEL, -stopX, outerY, stopX, outerKerbY, tag)
		addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, -stopX, outerKerbY + 0.2, stopX, outerKerbY + 0.4, tag)
		for _, st in ipairs(stops) do
			local bx0, bx1 = st[2] + 3.5, st[1] - 3.5
			if bx1 - bx0 > 4 then
				addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, bx0, kerbY - 3.6, bx1, kerbY - 3.4, tag)
				addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, bx0, kerbY - 3.6, bx0 + 0.2, kerbY - 0.3, tag)
				addRotaryRect(cs, transform, ROTARY_MARKING_MODEL, bx1 - 0.2, kerbY - 3.6, bx1, kerbY - 0.3, tag)
			end
		end
	end
	for _, st in ipairs(stops) do
		for _, m in ipairs(cfg.stopModels or {}) do
			local id, t = buildingModelTransf(m)
			addModelTo(cs.models, id, transform,
				transf.mul(transf.transl(vec3.new((st[1] + st[2]) / 2, kerbY, 0.18)), t), tag)
		end
	end
	for _, m in ipairs(cfg.models or {}) do
		local id, t = buildingModelTransf(m)
		addModelTo(cs.models, id, transform, t, tag)
	end

	-- street stubs at both ends, heading -X; the bus lane meets their right-hand driving lane
	J.streets = J.streets or {}
	local tng = ldir(transform, -BAY_STUB, 0, 0)
	local template = cfg.streetTemplate or "::/infrastructure/street/constructions/entrance_new.street_template"
	-- A neighbouring bay in the same row shares the joint: the +X side of the pair emits one street across it.
	local plus = f.side == layout.SIDE.PLUS_X
	local function neighbour(east)
		local c
		if east == plus then c = f.seg + w else c = f.seg - 1 end
		local occ = L.forecourtAt[f.side][0] and L.forecourtAt[f.side][0][c]
		return occ ~= nil and occ ~= slotId and layout.isBayModule(L.forecourts[occ] and L.forecourts[occ].module)
	end
	local params = { type = template, tramTrackType = "NO" }
	if neighbour(true) then
		table.insert(J.streets, {
			type = "STREET", params = params,
			edges = { { lpt(transform, stopX, roadY, 0), tng }, { lpt(transform, hx + BAY_STUB, roadY, 0), tng } },
			snapNodes = {},
		})
	else
		table.insert(J.streets, {
			type = "STREET", params = params,
			edges = { { lpt(transform, hx, roadY, 0), tng }, { lpt(transform, stopX, roadY, 0), tng } },
			snapNodes = { 0 },
		})
	end
	if not neighbour(false) then
		table.insert(J.streets, {
			type = "STREET", params = params,
			edges = { { lpt(transform, -stopX, roadY, 0), tng }, { lpt(transform, -hx, roadY, 0), tng } },
			snapNodes = { 1 },
		})
	end

	local cols = {}
	for s = f.seg, f.seg + w - 1 do cols[#cols + 1] = layout.forecourtColumnX(f.side, f.seg, w, s) end
	local function walkPoints(x1, x0)
		local xs = { x1, x0, (x1 + x0) / 2 }
		for _, x in ipairs(cols) do if x < x1 - 0.01 and x > x0 + 0.01 then xs[#xs + 1] = x end end
		table.sort(xs, function(a, b) return a > b end)
		local pts, last = {}, nil
		for _, x in ipairs(xs) do
			if not last or math.abs(x - last) > 0.01 then pts[#pts + 1] = { x, walkY, 0 } end
			last = x
		end
		return pts
	end
	J.busStops = J.busStops or {}
	for _, st in ipairs(stops) do
		local mid = (st[1] + st[2]) / 2
		local vl = layout.addCurveLane(cs, { { st[1], stopY, 0 }, { mid, stopY, 0 }, { st[2], stopY, 0 } },
			BUS_LANE_WIDTH, BUS_MODES, { -1, 0, 0 }, { -1, 0, 0 }, transform)
		local pts = walkPoints(st[1], st[2])
		local pl = layout.addLane(cs, pts, LANE_WIDTH, false, transform)
		local personEdges, personNodes = {}, {}
		for e = 0, #pts - 2 do
			personEdges[#personEdges + 1] = { pl, e }
			personNodes[#personNodes + 1] = { pl, 2 * e }
		end
		personNodes[#personNodes + 1] = { pl, 2 * (#pts - 2) + 1 }
		table.insert(J.busStops, {
			personEdges = personEdges,
			personNodes = personNodes,
			vehicleNode = { vl, 2 },
			vehicleEdges = { { vl, 0 }, { vl, 1 } },
			length = st[1] - st[2],
		})
	end

	-- sidewalk from the stop ends to the side edges (1 m inset so adjacent modules never share a border edge)
	for _, sx in ipairs({ 1, -1 }) do
		local ex = sx * (hx - 1)
		layout.addLane(cs, { { sx * stopX, walkY, 0 }, { ex, walkY, 0 }, { sx * hx, walkY, 0 } }, LANE_WIDTH, true, transform)
		local edge = { { ex, walkY, 0 } }
		for j = h - 1, 0, -1 do
			local y = -hy + C / 2 + j * C
			if y < walkY - 0.01 then
				edge[#edge + 1] = { ex, y, 0 }
				layout.addLane(cs, { { ex, y, 0 }, { sx * hx, y, 0 } }, LANE_WIDTH, true, transform)
			end
		end
		edge[#edge + 1] = { ex, -hy, 0 }
		layout.addLane(cs, edge, LANE_WIDTH, true, transform)
	end

	for s = f.seg, f.seg + w - 1 do
		local x = layout.forecourtColumnX(f.side, f.seg, w, s)
		layout.addLane(cs, { { x, walkY, 0 }, { x, hy, 0 } }, LANE_WIDTH, true, transform)
		if f.d == 0 then
			if L.buildingAt[f.side][s] then
				local gap = layout.forecourtGap(L, f.side, s)
				if gap > 0.01 then
					addBox(cs, transform, x - C / 2, hy, x + C / 2, hy + gap, nil, align, cfg.sidewalkGround or ROTARY_SIDEWALK)
				end
				layout.addLane(cs, { { x, hy, 0 }, { x, hy + gap + 3, 0 } }, LANE_WIDTH, false, transform)
			end
		end
	end
end

local function getModelsForecourt(captureParams, params)
	local res = {}
	local cfg = captureParams or {}
	for _, m in ipairs(cfg.cellModels or {}) do
		local id, t = buildingModelTransf(m)
		table.insert(res, { id = id, transf = t })
	end
	for _, m in ipairs(cfg.models or {}) do
		local id, t = buildingModelTransf(m)
		table.insert(res, { id = id, transf = t })
	end
	return res
end

local function getModelsConcourse(captureParams, params)
	local cfg = captureParams or {}
	local hw = cfg.halfWidth or CHW
	local gateY = math.max(1.5, hw - 1.5)
	local res = {
		{ id = FLOOR_DECK_MODEL, transf = beamTransf({ -10, 0, 0 }, { 10, 0, 0 }, hw * 2) },
		{ id = GATE_MODEL, transf = transf.transl(vec3.new(0, gateY, 0)) },
		{ id = GATE_MODEL, transf = transf.transl(vec3.new(0, -gateY, 0)) },
	}
	if cfg.roof then
		local rh = cfg.roof.height or 4.5
		table.insert(res, { id = FLOOR_DECK_MODEL, transf = beamTransf({ -10, 0, rh }, { 10, 0, rh }, hw * 2, cfg.roof.depthScale or 0.6) })
	end
	return res
end

local function getModelsBuilding(captureParams, params)
	local res = {}
	for _, m in ipairs(captureParams.models or {}) do
		local id, t = buildingModelTransf(m)
		table.insert(res, { id = id, transf = t })
	end
	return res
end

function data()
	return {
		track = {
			updateFn = updateTrack,
			getModelsFn = getModelsTrack,
		},
		platform = {
			updateFn = updatePlatform,
			getModelsFn = getModelsPlatform,
		},
		stairs = {
			updateFn = updateStairs,
			getModelsFn = getModelsStairs,
		},
		pdoors = {
			updateFn = updatePdoors,
			getModelsFn = getModelsPdoors,
		},
		signs = {
			updateFn = updateSigns,
			getModelsFn = getModelsSigns,
		},
		roof = {
			updateFn = updateRoof,
			getModelsFn = getModelsRoof,
		},
		building = {
			updateFn = updateBuilding,
			getModelsFn = getModelsBuilding,
		},
		concourse = {
			updateFn = updateConcourse,
			getModelsFn = getModelsConcourse,
		},
		underviaduct = {
			updateFn = updateUnderViaduct,
			getModelsFn = getModelsUnderViaduct,
		},
		forecourt = {
			updateFn = updateForecourt,
			getModelsFn = getModelsForecourt,
		},
		busrotary = {
			updateFn = updateBusRotary,
			getModelsFn = getModelsBusRotary,
		},
		busbay = {
			updateFn = updateBusBay,
			getModelsFn = getModelsBusRotary,
		},
	}
end
