local vec3 = require "::/scripts/vec3.tl"
local transf = require "::/scripts/mat4.tl"

local config = {
	length = 32,
	depth = 14,
	height = 11,
	models = {
		"jpst_station::/stations/jpst/perron/jpst_bldg_suburban.mdl",
	},
}

function data()
	return {
		availability = { yearFrom = 0, yearTo = 0 },
		menuCategory = {
			categories = {
				{ category = "modules_building", filterCategories = { "passenger" }, order = 12 },
			},
		},
		description = {
			name = _("JPST_BUILDING_SUBURBAN_NAME"),
			description = _("JPST_BUILDING_SUBURBAN_DESC"),
			icon = "::/stations/rail/modular_station/main_building_1_era_c.tga",
			previewIcon = "::/stations/rail/modular_station/main_building_1_era_c_preview@2x.tga",
			attributes = {
				cost = { 38000, -1 },
				maintenanceCost = { 5000, -1 },
			},
		},
		type = "jpst_building",
		metadata = {
			jpst_depth = 14,
			moreCapacity = { passenger = 70 },
			emissionConfig = { noise = 1, pollution = 2 },
			catchmentPassenger = { radius = 180 },
			comfortFactor = 0.2,
			price = 38000,
			maintenanceCost = 5000,
			snapPoint = transf.transl(vec3.new(0, -21, 0)),
		},
		updateScript = {
			fileName = "jpst_station::/stations/jpst/jpst_modules.script@building.updateFn",
			params = config,
		},
		getModelsScript = {
			fileName = "jpst_station::/stations/jpst/jpst_modules.script@building.getModelsFn",
			params = config,
		},
		builderAudioRes = "::/gui/construction/sound/buildoze_module.builder_audio",
	}
end
