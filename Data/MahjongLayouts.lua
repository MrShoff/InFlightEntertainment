-- Mahjong layouts (original to In-Flight Entertainment).
-- Coordinates are in half-tile units: a tile at (x, y, z) covers x..x+2 by y..y+2 on layer z,
-- so x/y steps of 1 give the half-offset tiles of the classic layouts.
-- rows = { { z, y, x1, x2 [, step] } ... } places tiles at x = x1, x1+step, ... x2 (step 2 by default).
-- Every layout has a multiple of four tiles (deals use 4 tiles of each face kind).
InFlightEntertainment_MahjongLayouts = {
    {
        key = "goldshire", name = "Goldshire Inn", blurb = "A cosy little stack for a short hop.",
        rows = {
            { 0, 0, 0, 10 }, { 0, 2, 0, 10 }, { 0, 4, 0, 10 }, { 0, 6, 0, 10 },
            { 0, 3, -2, -2 }, { 0, 3, 12, 12 },
            { 1, 2, 2, 8 }, { 1, 4, 2, 8 },
            { 2, 3, 4, 6 },
        },
    },
    {
        key = "moonwell", name = "Moonwell", blurb = "A ring of stones around a deep well.",
        rows = {
            { 0, 0, 4, 10 }, { 0, 2, 2, 12 },
            { 0, 4, 0, 4 }, { 0, 4, 10, 14 }, { 0, 6, 0, 4 }, { 0, 6, 10, 14 },
            { 0, 8, 2, 12 }, { 0, 10, 4, 10 },
            { 0, 5, 7, 7 }, { 1, 5, 7, 7 },
            { 1, 2, 4, 10 }, { 1, 8, 4, 10 },
            { 1, 4, 2, 2 }, { 1, 4, 12, 12 }, { 1, 6, 2, 2 }, { 1, 6, 12, 12 },
            { 2, 2, 6, 8 }, { 2, 8, 6, 8 }, { 2, 5, 2, 2 }, { 2, 5, 12, 12 },
        },
    },
    {
        key = "crossroads", name = "The Crossroads", blurb = "Four roads meet at a busy little hill.",
        rows = {
            { 0, 6, 0, 20 }, { 0, 8, 0, 20 },
            { 0, 0, 8, 12 }, { 0, 2, 8, 12 }, { 0, 4, 8, 12 },
            { 0, 10, 8, 12 }, { 0, 12, 8, 12 }, { 0, 14, 8, 12 },
            { 1, 6, 8, 12 }, { 1, 8, 8, 12 },
            { 1, 7, 0, 0 }, { 1, 7, 20, 20 }, { 1, 7, 4, 4 }, { 1, 7, 16, 16 },
            { 1, 0, 10, 10 }, { 1, 14, 10, 10 }, { 1, 2, 10, 10 }, { 1, 12, 10, 10 },
            { 2, 7, 8, 12 }, { 3, 7, 9, 11 }, { 4, 7, 10, 10 },
        },
    },
    {
        key = "zeppelin", name = "Zeppelin", blurb = "Goblin engineering, mostly airtight.",
        rows = {
            { 0, 0, 4, 16 }, { 0, 2, 0, 20 }, { 0, 4, 0, 20 }, { 0, 6, 4, 16 },
            { 0, 8, 7, 13 }, { 0, 0, 22, 22 }, { 0, 6, 22, 22 }, { 0, 3, -2, -2 },
            { 1, 2, 4, 16 }, { 1, 4, 4, 16 },
            { 2, 3, 6, 14 },
            { 3, 3, 9, 11 },
        },
    },
    {
        key = "keep", name = "Stormwind Keep", blurb = "Thick walls, four towers and a tall keep.",
        rows = {
            { 0, 0, 0, 14 }, { 0, 2, 0, 14 }, { 0, 4, 0, 14 }, { 0, 6, 0, 14 }, { 0, 8, 0, 14 },
            { 1, 2, 2, 12 }, { 1, 4, 2, 12 }, { 1, 6, 2, 12 },
            { 1, 0, 0, 0 }, { 1, 0, 14, 14 }, { 1, 8, 0, 0 }, { 1, 8, 14, 14 },
            { 2, 3, 4, 10 }, { 2, 5, 4, 10 },
            { 3, 4, 6, 8 },
        },
    },
    {
        key = "portal", name = "Dark Portal", blurb = "Two great pillars and a heavy lintel.",
        rows = {
            { 0, 0, 0, 22 },
            { 0, 2, 0, 2 }, { 0, 4, 0, 2 }, { 0, 6, 0, 2 }, { 0, 8, 0, 2 }, { 0, 10, 0, 2 }, { 0, 12, 0, 2 },
            { 0, 2, 20, 22 }, { 0, 4, 20, 22 }, { 0, 6, 20, 22 }, { 0, 8, 20, 22 }, { 0, 10, 20, 22 }, { 0, 12, 20, 22 },
            { 0, 14, 0, 22 },
            { 1, 0, 0, 22 },
            { 1, 2, 0, 2 }, { 1, 4, 0, 2 }, { 1, 6, 0, 2 }, { 1, 8, 0, 2 }, { 1, 10, 0, 2 }, { 1, 12, 0, 2 },
            { 1, 2, 20, 22 }, { 1, 4, 20, 22 }, { 1, 6, 20, 22 }, { 1, 8, 20, 22 }, { 1, 10, 20, 22 }, { 1, 12, 20, 22 },
            { 2, 0, 8, 14 },
        },
    },
    {
        key = "turtle", name = "Shen-zin Su", blurb = "The great turtle: all 144 tiles, for the long flights.",
        rows = {
            { 0, 0, 2, 24 }, { 0, 2, 6, 20 }, { 0, 4, 4, 22 }, { 0, 6, 2, 24 },
            { 0, 8, 2, 24 }, { 0, 10, 4, 22 }, { 0, 12, 6, 20 }, { 0, 14, 2, 24 },
            { 0, 7, 0, 0 }, { 0, 7, 26, 28 },
            { 1, 2, 8, 18 }, { 1, 4, 8, 18 }, { 1, 6, 8, 18 }, { 1, 8, 8, 18 }, { 1, 10, 8, 18 }, { 1, 12, 8, 18 },
            { 2, 4, 10, 16 }, { 2, 6, 10, 16 }, { 2, 8, 10, 16 }, { 2, 10, 10, 16 },
            { 3, 6, 12, 14 }, { 3, 8, 12, 14 },
            { 4, 7, 13, 13 },
        },
    },
}
