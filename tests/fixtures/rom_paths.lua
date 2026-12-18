-- Literal filenames: these values must not pass through display-title normalization.
return {
    literal = {
        "God of War  Chains of Olympus.iso",
        " Leading space.iso",
        "Trailing space.iso ",
        "L' aventure.iso",
        'A "quoted" game.iso',
        "Ação – 日本語.iso",
        "Dollar $HOME and `echo test`.iso",
        "Parent folder/A  game.iso",
    },
    duplicate_title = {
        { directory = "/mnt/mmc/ROMS/PSP", filename = "Same Title.iso" },
        { directory = "/mnt/sdcard/ROMS/PSP", filename = "Same Title.iso" },
        { directory = "/mnt/sdcard/ROMS/PSP/Alt", filename = "Same Title.iso" },
    },
    collision_groups = { "PSP-A", "PSP_A", "PSP A" },
}
