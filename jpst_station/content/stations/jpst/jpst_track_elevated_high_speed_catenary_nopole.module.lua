local vec3 = require "::/scripts/vec3.tl"
local transf = require "::/scripts/mat4.tl"

function data()
	return {
		availability = { yearFrom = 0, yearTo = 0 },
		menuCategory = {
			categories = {
				{ category = "modules_tracks", order = 132 },
			},
		},
		description = {
			name = _("JPST_TRACK_ELEVATED_HIGH_SPEED_CATENARY_NOPOLE_NAME"),
			description = _("JPST_TRACK_ELEVATED_DESC"),
			icon = "jpst_station::/stations/jpst/icons/track_elevated_high_speed_cat_np.tga",
			previewIcon = "::/infrastructure/track/high_speed/high_speed_catenary_preview.tga",
		},
		type = "jpst_track_elevated",
		metadata = {
			track = true,
			jpst_width = 5,
			jpst_level = "elevated",
			jpst_trackTemplate = "jpst_station::/infrastructure/jpst_track/high_speed_catenary_nopole.street_template",
			jpst_catenary = true,
			jpst_noPole = true,
			catenaryAdd = nil,
			catenaryRemove = "jpst_station::/stations/jpst/jpst_track_elevated_high_speed.module",
			price = 180000,
			maintenanceCost = 18000,
		},
		updateScript = {
			fileName = "jpst_station::/stations/jpst/jpst_modules.script@track.updateFn",
			params = {
				template = "jpst_station::/infrastructure/jpst_track/high_speed_catenary_nopole.street_template",
				catenary = true,
			},
		},
		getModelsScript = {
			fileName = "jpst_station::/stations/jpst/jpst_modules.script@track.getModelsFn",
			params = {},
		},
		builderAudioRes = "::/gui/construction/sound/buildoze_module.builder_audio",
	}
end
