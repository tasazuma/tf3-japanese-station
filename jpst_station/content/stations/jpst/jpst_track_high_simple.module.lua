local vec3 = require "::/scripts/vec3.tl"
local transf = require "::/scripts/mat4.tl"

function data()
	return {
		availability = { yearFrom = 0, yearTo = 0 },
		menuCategory = {
			categories = {
				{ category = "modules_tracks", order = 210 },
			},
		},
		description = {
			name = _("JPST_TRACK_HIGH_SIMPLE_NAME"),
			description = _("JPST_TRACK_HIGH_DESC"),
			icon = "jpst_station::/stations/jpst/icons/track_high_simple.tga",
			previewIcon = "::/infrastructure/track/simple/simple_preview.tga",
		},
		type = "jpst_track_high",
		metadata = {
			track = true,
			jpst_width = 5,
			jpst_level = "high",
			jpst_trackTemplate = "::/infrastructure/track/simple/simple.street_template",
			jpst_catenary = false,
			jpst_noPole = false,
			catenaryAdd = "jpst_station::/stations/jpst/jpst_track_high_simple_catenary.module",
			catenaryRemove = nil,
			price = 120000,
			maintenanceCost = 12000,
		},
		updateScript = {
			fileName = "jpst_station::/stations/jpst/jpst_modules.script@track.updateFn",
			params = {
				template = "::/infrastructure/track/simple/simple.street_template",
				catenary = false,
			},
		},
		getModelsScript = {
			fileName = "jpst_station::/stations/jpst/jpst_modules.script@track.getModelsFn",
			params = {},
		},
		builderAudioRes = "::/gui/construction/sound/buildoze_module.builder_audio",
	}
end
