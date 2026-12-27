local vec3 = require "::/scripts/vec3.tl"
local transf = require "::/scripts/mat4.tl"

function data()
	return {
		availability = { yearFrom = 0, yearTo = 0 },
		menuCategory = {
			categories = {
				{ category = "modules_building", filterCategories = { "passenger" }, order = 23 },
			},
		},
		description = {
			name = _("JPST_UNDERVIADUCT_BRICK_NAME"),
			description = _("JPST_UNDERVIADUCT_BRICK_DESC"),
			icon = "::/stations/rail/modular_station/stairs.tga",
			previewIcon = "::/stations/rail/modular_station/stairs_preview@2x.tga",
			attributes = {
				cost = { 140000, -1 },
				maintenanceCost = { 14000, -1 },
			},
		},
		type = "jpst_underviaduct",
		metadata = {
			jpst_underviaduct = true,
			moreCapacity = { passenger = 50 },
			emissionConfig = { noise = 1, pollution = 1 },
			catchmentPassenger = { radius = 200 },
			comfortFactor = 0.1,
			price = 140000,
			maintenanceCost = 14000,
		},
		updateScript = {
			fileName = "jpst_station::/stations/jpst/jpst_modules.script@underviaduct.updateFn",
			params = {
				columns = {
				models = {
					{ id = "jpst_station::/stations/jpst/perron/jpst_viaduct_brick_pier.mdl", transf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 } },
				},
				ys = { -15, -5, 5, 15 }, minGap = 6,
			},
				beams = {
				models = {
					{ id = "jpst_station::/stations/jpst/perron/jpst_viaduct_brick_beam.mdl", transf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 } },
				},
			},
				exitModels = {
				{ id = "::/assets/stations/street/tickets_era_c_1.mdl", x = 3.5, y = 2.5, rotZ = -90 },
				{ id = "::/assets/stations/street/tickets_era_c_1.mdl", x = 3.5, y = 3.6, rotZ = -90 },
				{ id = "::/assets/stations/street/tickets_era_c_1.mdl", x = -3.5, y = 2.5, rotZ = 90 },
				{ id = "::/assets/stations/street/tickets_era_c_1.mdl", x = -3.5, y = 3.6, rotZ = 90 },
				},
				hallModels = {},
				shops = {
				models = {
					{ id = "jpst_station::/stations/jpst/perron/jpst_under_shop_brick.mdl", transf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 } },
				},
				height = 5.6, fullWidth = true, inset = 0.15, arcadeWidth = 4.6, arcadeMinWidth = 14,
				ranges = { { -20.0, -15.55 }, { -14.45, -5.55 }, { 5.55, 14.45 }, { 15.55, 20.0 } },
			},
			},
		},
		getModelsScript = {
			fileName = "jpst_station::/stations/jpst/jpst_modules.script@underviaduct.getModelsFn",
			params = {
				columns = {
				models = {
					{ id = "jpst_station::/stations/jpst/perron/jpst_viaduct_brick_pier.mdl", transf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 } },
				},
				ys = { -15, -5, 5, 15 }, minGap = 6,
			},
				beams = {
				models = {
					{ id = "jpst_station::/stations/jpst/perron/jpst_viaduct_brick_beam.mdl", transf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 } },
				},
			},
				exitModels = {
				{ id = "::/assets/stations/street/tickets_era_c_1.mdl", x = 3.5, y = 2.5, rotZ = -90 },
				{ id = "::/assets/stations/street/tickets_era_c_1.mdl", x = 3.5, y = 3.6, rotZ = -90 },
				{ id = "::/assets/stations/street/tickets_era_c_1.mdl", x = -3.5, y = 2.5, rotZ = 90 },
				{ id = "::/assets/stations/street/tickets_era_c_1.mdl", x = -3.5, y = 3.6, rotZ = 90 },
				},
				hallModels = {},
				shops = {
				models = {
					{ id = "jpst_station::/stations/jpst/perron/jpst_under_shop_brick.mdl", transf = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 } },
				},
				height = 5.6, fullWidth = true, inset = 0.15, arcadeWidth = 4.6, arcadeMinWidth = 14,
				ranges = { { -20.0, -15.55 }, { -14.45, -5.55 }, { 5.55, 14.45 }, { 15.55, 20.0 } },
			},
			},
		},
		builderAudioRes = "::/gui/construction/sound/buildoze_module.builder_audio",
	}
end
