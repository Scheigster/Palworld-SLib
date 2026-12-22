local view = require("SLib.inventory_view")

return function(activate)
    return view.declare({
        owner = "SLibDemo",
        activate = activate,
        slots = {
            { row = 1, title = "Reserve", key = "reserve", empty_icon = "PalSphere" },
            {
                row = 2,
                title = "Samples",
                key = "samples",
                empty_icon = "PalSphere_Mega",
                grid = {
                    row = 3,
                    title = "Preview",
                    items = {
                        { key = "sample1", empty_icon = "PalSphere_Giga" },
                        { key = "sample2", empty_icon = "PalSphere_Tera" },
                        { key = "sample3", empty_icon = "PalSphere_Master" },
                        { key = "sample4", empty_icon = "PalSphere_Legend" },
                    },
                },
            },
        },
    })
end
