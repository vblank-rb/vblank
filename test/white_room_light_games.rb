# frozen_string_literal: true

# A tiled room drawn all in white with a light at (120, 80), for the tests of a light whose shape
# reads `frames_since_power_on`: the interpreter's, the Advance's and the cartridge's.
module WhiteRoomLightGames
  # The game block: the room and the light, then +rest+, which is handed the light and writes its
  # shape and the game loop.
  private def lit_room_block(dark: 75, &rest)
    proc do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      instance_exec(spotlight(at: [120, 80], radius: 40, dark: dark), &rest)
    end
  end
end
