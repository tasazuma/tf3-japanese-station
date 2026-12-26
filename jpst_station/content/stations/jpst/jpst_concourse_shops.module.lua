local vec3 = require "::/scripts/vec3.tl"
local transf = require "::/scripts/mat4.tl"

local config = {
	halfWidth = 7.5,
	roof = { height = 4.5, depthScale = 0.6 },
	pillars = { height = 4.5, width = 0.45, step = 10 },
	shops = {
		models = {
			{ id = "::/infrastructure/bridge/concrete/c_pillar_small_rep_m.mdl", transf = { 1 / 2.112, 0, 0, 0, 0, 1 / 3, 0, 0, 0, 0, 1 / 4, 0, 0.5, 0, 0, 1 } },
			{ id = "::/infrastructure/bridge/concrete/c_pillar_small_rep_m.mdl", transf = { 0, 1 / 2.112, 0, 0, -1 / 3, 0, 0, 0, 0, 0, 1 / 4, 0, 1, 0.5, 0, 1 } },
		},
		depth = 3.2,
		height = 3.6,
		clearance = 2.6,
		minLen = 3.0,
	},
}

function data()
	return {
		availability = { yearFrom = 0, yearTo = 0 },
		menuCategory = {
			categories = {
				{ category = "modules_building", filterCategories = { "passenger" }, order = 22 },
			},
		},
		description = {
			name = _("JPST_CONCOURSE_SHOPS_NAME"),
			description = _("JPST_CONCOURSE_SHOPS_DESC"),
			icon = "::/stations/rail/modular_station/stairs.tga",
			previewIcon = "::/stations/rail/modular_station/stairs_preview@2x.tga",
			attributes = {
				cost = { 240000, -1 },
				maintenanceCost = { 24000, -1 },
			},
		},
		type = "jpst_concourse",
		metadata = {
			jpst_concourse = true,
			moreCapacity = { passenger = 100 },
			emissionConfig = { noise = 1, pollution = 2 },
			catchmentPassenger = { radius = 200 },
			comfortFactor = 0.1,
			price = 240000,
			maintenanceCost = 24000,
		},
		updateScript = {
			fileName = "jpst_station::/stations/jpst/jpst_modules.script@concourse.updateFn",
			params = config,
		},
		getModelsScript = {
			fileName = "jpst_station::/stations/jpst/jpst_modules.script@concourse.getModelsFn",
			params = config,
		},
		builderAudioRes = "::/gui/construction/sound/buildoze_module.builder_audio",
	}
end
