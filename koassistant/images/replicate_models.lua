--[[--
Replicate's listed image models: plain data, one entry per model, read by
ModelLists (the model row's list, the first entry the default) and by
ImageGenerator (what Shape and Detail become for each model). A model that
is not listed here is reached by typing its ID (owner/name) in the model
row; it is sent the prompt and a conservative aspect ratio only.

Each entry:
  id      the model as Replicate names it (owner/name)
  name    its name in the model row's list
  ratios  the aspect_ratio values the model takes (Shape sends the nearest;
          only "w:h" values: an enum's match_input_image, auto or exact
          sizes are no candidates)
  area    instead of ratios, for a model that takes a width and a height and
          no ratio: { draft = n, standard = n, best = n }, the most pixels a
          picture has at each Detail setting (Shape gives the proportions)
  longest with area: the most pixels the model takes on one side
  input   fixed inputs sent with every picture (nil = none)
  detail  optional: { draft = {...}, standard = {...}, best = {...} }, the
          inputs each Detail setting adds; without it the Detail row is
          grayed (an area is a Detail mapping too)
  loosest optional: the inputs that ask the model for its least strict
          content filter (a tolerance's top value, a safety checker turned
          off, OpenAI's low moderation), sent unless the Content Filter
          setting says Provider default; a model whose schema has no such
          input has none
  change  optional: how the model takes a picture it is to change (Change
          picture…): { field = the input the picture goes in, list = true
          where that input is a list, ratio = the aspect_ratio value that
          keeps the picture's own proportions (without one the nearest of
          `ratios` is sent), first = true for the model a change goes to when
          the one that drew the picture takes none }. A model whose schema has
          no such input has none, and draws new pictures only

Source: each model's input schema as Replicate's API served it on
2026-12-06 (GET /v1/models/<owner>/<name>; FLUX 3.1 Image's on 2026-12-08;
the filter inputs of those seven on 2026-12-22; Z-Image Turbo's and Seedream
4.5's whole on 2026-12-24; the picture inputs of all nine on 2026-12-25). A field the schema names is sent
only with a value its enum or its range allows (Replicate refuses a value
outside them, with a 422 that names the input or a 500 that says nothing:
`lua tests/model_audit.lua --images replicate` compares each `loosest` and
`change` with the schema); png wherever output_format offers it, so the picture's type
does not change with the model's default.
]]

return {
    -- The default: the fastest of them (a small picture finished in under
    -- three seconds when the API was tried on 2026-12-06), so Draft, the
    -- default Detail, stays quick
    {
        id = "black-forest-labs/flux-schnell",
        name = "FLUX Schnell",
        ratios = { "1:1", "16:9", "21:9", "3:2", "2:3", "4:5", "5:4", "3:4", "4:3", "9:16", "9:21" },
        input = { output_format = "png", num_outputs = 1 },
        loosest = { disable_safety_checker = true },
    },
    -- The other quick and cheap one. It takes a width and a height (64 to 2048) and
    -- ignores an aspect_ratio. Billed by the step of the size ASKED for: $0.005 up to
    -- 1,000,000 pixels, the next step up to 2,000,000 ($0.01 by its readme; its price
    -- table can be read as $0.02); 1024x1024, its own default, is over the first. It
    -- draws in sizes of its own near the one asked (2026-12-24: 864x1152 came as
    -- 896x1216, 1216x1616 as 1168x1536), a Draft a little over the first step and
    -- billed as the first all the same (`resolution_target` in the prediction)
    {
        id = "prunaai/z-image-turbo",
        name = "Z-Image Turbo",
        area = { draft = 1000000, standard = 1000000, best = 2000000 },
        longest = 2048,
        input = { output_format = "png" },
        loosest = { enable_safety_filter = false },   -- its default today; sent, so that it stays so
    },
    {
        id = "google/nano-banana-2.1",
        name = "Nano Banana 2.1",
        ratios = { "1:1", "1:4", "1:8", "2:3", "3:2", "3:4", "4:1", "4:3", "4:5", "5:4", "8:1", "9:16", "16:9",
            "21:9" },
        input = { output_format = "png" },
        -- as Gemini's own Nano Banana 2.1 is drawn: 2K at Best, 1K otherwise
        detail = { draft = { resolution = "1K" }, standard = { resolution = "1K" }, best = { resolution = "2K" } },
        change = { field = "image_input", list = true, ratio = "match_input_image" },
    },
    -- The FLUX generation OpenRouter's list carries too (black-forest-labs/flux-3-1-image
    -- there; B884): fast mode at Draft ($0.015 at 1 MP), quality at Standard ($0.03)
    -- and Best (2 MP). FLUX Schnell stays the default: nothing else here is as quick
    -- or as cheap, and OpenRouter has neither it nor a FLUX that small but Klein,
    -- which Replicate does not serve.
    {
        id = "black-forest-labs/flux-3.1-image",
        name = "FLUX 3.1 Image",
        ratios = { "21:9", "2:1", "16:9", "3:2", "7:5", "4:3", "5:4", "1:1", "4:5", "3:4", "5:7", "2:3", "9:16",
            "1:2", "9:21" },
        input = { output_format = "png" },
        detail = { draft = { mode = "fast", resolution = "1MP" }, standard = { mode = "quality", resolution = "1MP" },
            best = { mode = "quality", resolution = "2MP" } },
        loosest = { safety_tolerance = 4 },   -- 0 (the strictest) to 4, its default 2
        -- `first`: five changes one after another took 5 s each and kept the people,
        -- the framing and the lettering (2026-12-25)
        change = { field = "images", list = true, ratio = "match_first_image", first = true },
    },
    {
        id = "black-forest-labs/flux-2-pro",
        name = "FLUX.2 Pro",
        ratios = { "1:1", "16:9", "3:2", "2:3", "4:5", "5:4", "9:16", "3:4", "4:3" },
        input = { output_format = "png" },
        detail = { draft = { resolution = "1 MP" }, standard = { resolution = "1 MP" }, best = { resolution = "2 MP" } },
        loosest = { safety_tolerance = 5 },   -- 1 (the strictest) to 5, its default 2
        change = { field = "input_images", list = true, ratio = "match_input_image" },
    },
    {
        id = "bytedance/seedream-5-lite",
        name = "Seedream 5 Lite",
        ratios = { "1:1", "4:3", "3:4", "16:9", "9:16", "3:2", "2:3", "21:9" },
        input = { output_format = "png", max_images = 1 },
        -- 2K is its smallest size
        detail = { draft = { size = "2K" }, standard = { size = "2K" }, best = { size = "3K" } },
        change = { field = "image_input", list = true, ratio = "match_input_image" },
    },
    {
        id = "bytedance/seedream-4.5",
        name = "Seedream 4.5",
        ratios = { "1:1", "4:3", "3:4", "4:5", "5:4", "16:9", "9:16", "3:2", "2:3", "21:9", "9:21" },
        -- 2K is its smallest size and 4K the next: sixteen million pixels, more than an
        -- e-reader shows or opens easily, so it has no Detail. It takes no output_format
        input = { size = "2K", max_images = 1 },
        loosest = { disable_safety_checker = true },
        change = { field = "image_input", list = true, ratio = "match_input_image" },
    },
    {
        id = "openai/gpt-image-2.6-flare",
        name = "GPT Image 2.6 Flare",
        ratios = { "1:1", "3:2", "2:3", "4:3", "3:4", "16:9", "9:16" },
        input = { output_format = "png", number_of_images = 1 },
        detail = { draft = { quality = "low" }, standard = { quality = "medium" }, best = { quality = "high" } },
        loosest = { moderation = "low" },   -- OpenAI's own field: auto (its default) or low
        change = { field = "input_images", list = true, ratio = "auto" },
    },
    {
        id = "alibaba/qwen-image-3-pro",
        name = "Qwen Image 3 Pro",
        ratios = { "1:1", "16:9", "9:16", "4:3", "3:4", "3:2", "2:3", "2:1", "1:2" },
        change = { field = "image" },
    },
}
