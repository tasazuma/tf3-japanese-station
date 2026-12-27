local vec3 = require "::/scripts/vec3.tl"
local transf = require "::/scripts/mat4.tl"

local config = {
	length = 24,
	depth = 12,
	height = 8,
	models = {
		"jpst_station::/stations/jpst/perron/jpst_bldg_wooden.mdl",
	},
}

function data()
	return {
		availability = { yearFrom = 0, yearTo = 0 },
		menuCategory = {
			categories = {
				{ category = "modules_building", filterCategories = { "passenger" }, order = 11 },
			},
		},
		description = {
			name = _("JPST_BUILDING_WOODEN_NAME"),
			description = _("JPST_BUILDING_WOODEN_DESC"),
			icon = "::/stations/rail/modular_station/main_building_1_era_a.tga",
			previewIcon = "::/stations/rail/modular_station/main_building_1_era_a_preview@2x.tga",
			attributes = {
				cost = { 22000, -1 },
				maintenanceCost = { 3000, -1 },
			},
		},
		type = "jpst_building",
		metadata = {
			jpst_depth = 12,
			moreCapacity = { passenger = 40 },
			emissionConfig = { noise = 1, pollution = 2 },
			catchmentPassenger = { radius = 180 },
			comfortFactor = 0.15,
			price = 22000,
			maintenanceCost = 3000,
			snapPoint = transf.transl(vec3.new(0, -19, 0)),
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
