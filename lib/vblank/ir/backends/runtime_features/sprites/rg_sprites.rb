# frozen_string_literal: true

# Sprites and their draw order (Reference#exec_present_objects and the sprites it keeps): the sprites
# on screen this frame, taken off and put back on a picture that stays, kept for a picture that is
# built again, turned and resized, left out of a crowded line, shown over a painted screen, and put
# into blocks while the picture is pixelated. Also the order a worked-out draw order places them in,
# and the collision test that reads their pictures. A runtime feature (backends/runtime_features.rb):
# joined into the runtime's class after rg_screen.rb for a game that declares a sprite. rg_sprites.c
# says how, rule for rule; this is that file written again, method for method.

# The state of the sprites: those on screen this frame (being set) and as the last rebuild draws them,
# where each was last drawn straight onto the picture by its number (Reference @obj_prev), the layer in
# front of a painted picture (one colour or nil for each cell; nil itself while none is up), and the
# size of the blocks a kept sprite is being painted in.
def rg_sprites_setup
  @rg_drawing = []
  @rg_sprite_layer = []
  @rg_last_drawn = Array.new(RG_MAX_SPRITES)
  @rg_over_picture = nil
  @rg_sprite_block = 1
end

# One sprite on screen this frame. One that turns or resizes carries its angle and its size for
# this frame, and whether its size ever changes. One that loses slices to a crowded line keeps them
# as +cuts+, three numbers a slice: the line, the piece and its first column left out
# (#rg_mark_slices_left_out). Each carries the see-through layer it is in and the furthest forward a
# placed fade's layer can be and still leave it as drawn, as it was put on screen (rg_sprites.c's
# placed_object).
RgPlaced = Struct.new(:sprite, :image, :x, :y, :level, :see_through, :fade_place, :turned, :angle, :size, :resizes, :cuts)

RG_NO_PLACE = -1
# The passes before the sprites of a crowded row that lost nothing drawn are looked at again
# (#rg_tell_crowded_rows).
RG_CROWD_LOOK_AGAIN_PASSES = 30
# What a console draws on one row, as CrowdedRows asks it.
RgLineLimit = Struct.new(:pieces, :slivers, :pixels)
# The display counts the rows of a turned sprite's box in this many lines that come round.
RG_TURNED_BOX_LINES = 256

# Reference#set_see_through_for, for a sprite: the same, and what is painted is a sprite's, so it
# is mixed with the picture as it is with no sprite on it and stays off that picture.
def rg_mix_as_sprite(placed)
  rg_mix_as_layer(placed.see_through)
  @rg_painting_sprite = true
end

# The screen row the box row +row+ of a turned sprite lands on when the box's first row is at
# +top+, or -1 for a line below the screen, where the box stands unseen (Reference::TurnedBox): the
# display counts the rows of a sprite's box in lines that come round, and the screen is fewer.
def rg_turned_box_line(top, row)
  line = (top + row) % RG_TURNED_BOX_LINES
  line < RG_SCREEN_HEIGHT ? line : -1
end

# TurnedBox.rows_shown's first test, with Affine.rows_reached: a sprite is drawn at all only while
# some of the rows its picture can reach are on the screen. A picture that +resizes+ can fill its
# whole box; one that only turns stays within a square as wide as its diagonal, and a pixel each
# side, about the middle.
def rg_turned_box_on_screen?(top, width, height, resizes)
  first = 0
  past = height * 2
  if resizes == 0
    reach = Integer.sqrt((width * width) + (height * height)) + 2
    first = height - (reach / 2)
    past = first + reach
  end
  top + past > 0 && top + first < RG_SCREEN_HEIGHT
end

# Reference#blit_image_transformed: a picture turned +angle+ degrees clockwise and drawn at +size+,
# about its own middle, its top left as drawn at (x, y). The console walks the patch of screen the
# sprite can cover — twice the picture each way, centered on it — and for each pixel works back
# through the turn to the pixel of the picture that lands there; one that falls outside the picture
# is not drawn. A screen pixel is taken at its whole coordinate and the answer rounded down.
def rg_blit_image_turned(image, x, y, angle, size, resizes)
  art, start, width, height, colors = rg_picture_of(image)
  one_th = @rg_game_turn_rules[1]
  turn_cos, turn_sin = rg_affine_matrix(angle % 360, size)
  left = x - (width / 2)
  top = y - (height / 2)
  return unless rg_turned_box_on_screen?(top, width, height, resizes)

  (height * 2).times do |iy|
    line = rg_turned_box_line(top, iy)
    next if line < 0

    dy = iy - height
    (width * 2).times do |ix|
      dx = ix - width
      from_x = (((turn_cos * dx) + (turn_sin * dy)) / one_th) + (width / 2)
      from_y = (((-turn_sin * dx) + (turn_cos * dy)) / one_th) + (height / 2)
      next if from_x < 0 || from_x >= width || from_y < 0 || from_y >= height

      color = art[start + (from_y * width) + from_x]
      color = art[colors + color] if colors && color != RG_NOT_DRAWN
      rg_set_pixel(left + ix, line, color) if color != RG_NOT_DRAWN
    end
  end
end

# --- how many sprites a line of the screen shows (rg_screen.c's, Backends::SpriteLines) ---
#
# @rg_game_image_pieces: how many images are listed, the game's entry reach (#rg_piece_takes_entry?),
# then where each image's pieces start, and there (or in the list the start file gives,
# #rg_screen_image_pieces) how many, then each one's across, down, width and height. RG_SPRITE_PIECES_A_LINE is 0 where every
# piece is drawn, RG_SPRITE_SLIVERS_A_LINE and RG_SPRITE_PIXELS_A_LINE 0 where those are not counted,
# and RG_SPRITE_PIECES_A_SCREEN 0 where the table holds every piece.
RG_SLIVER = 8
RG_PIECE_NUMBERS = 4

# rg_sprites.c's piece_on_screen
def rg_piece_on_screen?(left, top, width, height)
  left > -width && left < RG_SCREEN_WIDTH && top > -height && top < RG_SCREEN_HEIGHT
end

# rg_sprites.c's piece_takes_entry
def rg_piece_takes_entry?(left, top, width, height)
  reach = @rg_game_image_pieces[1]
  rg_piece_on_screen?(left, top, width > reach ? width : reach, height > reach ? height : reach)
end

# What a line's limit is worked out in, kept from pass to pass, so working it out makes no object:
# each Array is written by place and only grows, and what a pass holds is counted beside it.
#
#   @rg_slice_order   the sprites' places, front-most first (the table's order)
#   @rg_take_*        the table's entries, one a piece that takes one: its sprite, piece, left, top,
#                     width and height
#   @rg_line_head/_tail  the first and last node on each screen line, -1 for none
#   @rg_node_*        the nodes, one a piece on a line: its entry, the next node on the line (-1 for
#                     none), and its first column left out (its width for none)
#   @rg_line_kept     the nodes a line keeps, while its limit is worked out
def rg_slice_buffers
  return if @rg_slice_order

  @rg_slice_order = []
  @rg_take_sprite = []
  @rg_take_numbers = [] # piece, left, top, width, height: five an entry
  @rg_line_head = Array.new(RG_SCREEN_HEIGHT, -1)
  @rg_line_tail = Array.new(RG_SCREEN_HEIGHT, -1)
  @rg_node_take = []
  @rg_node_next = []
  @rg_node_from = []
  @rg_line_kept = []
end

# SpriteLines.limit_slivers, over the +count+ nodes @rg_line_kept holds.
def rg_limit_slivers(count)
  fetched = 0
  i = count - 1
  while i >= 0
    node = @rg_line_kept[i]
    take = 5 * @rg_node_take[node]
    left = @rg_take_numbers[take + 1]
    width = @rg_take_numbers[take + 3]
    offset = 0
    while offset < width
      sliver = left + offset
      if sliver > -RG_SLIVER && sliver < RG_SCREEN_WIDTH
        if fetched == RG_SPRITE_SLIVERS_A_LINE
          @rg_node_from[node] = offset
          break
        end
        fetched += 1
      end
      offset += RG_SLIVER
    end
    i -= 1
  end
end

# SpriteLines.limit_pixels, over the same.
def rg_limit_pixels(count)
  spent = 0
  i = 0
  while i < count
    node = @rg_line_kept[i]
    width = @rg_take_numbers[(5 * @rg_node_take[node]) + 3]
    if spent + width > RG_SPRITE_PIXELS_A_LINE
      left = RG_SPRITE_PIXELS_A_LINE - spent
      @rg_node_from[node] = left < 0 ? 0 : left
    end
    spent += width
    i += 1
  end
end

# A slice left out of +sprite+: on +line+, of +piece+, from column +from+. A sprite's cuts are one
# list, three numbers a slice, and the list is its sprite number's, kept from pass to pass
# (@rg_cut_lists) and written by place, so it takes no new memory once it is long enough;
# rg_trim_cuts cuts it to what this pass wrote. A sprite the last pass kept for a rebuild may hold
# the same list: it is only ever compared with this pass's, whose places decide every cut, so a list
# both hold is the same for both.
def rg_note_cut(sprite, line, piece, from)
  number = sprite.sprite
  lists = (@rg_cut_lists ||= Array.new(RG_MAX_SPRITES))
  used = (@rg_cut_used ||= Array.new(RG_MAX_SPRITES, -1)) # how much of each list this pass wrote; -1 for none
  cuts = sprite.cuts
  unless cuts
    # A sprite number placed twice in one pass: the second takes a list of its own.
    return sprite.cuts = [line, piece, from] if used[number] >= 0

    cuts = sprite.cuts = (lists[number] ||= [])
    used[number] = 0
  end
  return cuts << line << piece << from unless cuts.equal?(lists[number])

  at = used[number]
  cuts[at] = line
  cuts[at + 1] = piece
  cuts[at + 2] = from
  used[number] = at + 3
end

# Each kept list of cuts in +placed+ cut to the slices this pass wrote in it, and made free for the
# next pass.
def rg_trim_cuts(placed)
  used = @rg_cut_used or return
  placed.each do |sprite|
    cuts = sprite.cuts or next
    number = sprite.sprite
    next unless cuts.equal?(@rg_cut_lists[number])

    cuts.pop while cuts.length > used[number]
    used[number] = -1
  end
end

# Reference#mark_slices_left_out: each sprite that loses slices to a crowded line, or pieces to a
# full table, keeps them as its +cuts+, three numbers a slice: the line, the piece and its first
# column left out. The table lists them front-most first: the deepest level last, and inside a
# level the one drawn last first, and is filled from the end RG_SPRITE_TABLE_FROM_BACK names. Each
# line's pieces are gathered in that order, then held to the line's limit. Worked out in buffers kept
# from pass to pass (#rg_slice_buffers), so a pass makes no object here but a sprite's list of cuts.
def rg_mark_slices_left_out(placed)
  placed.each { |sprite| sprite.cuts = nil }
  return if (RG_SPRITE_PIECES_A_LINE == 0 && RG_SPRITE_PIECES_A_SCREEN == 0) || placed.empty?

  rg_slice_buffers
  order = @rg_slice_order
  count = placed.length
  # The deepest level last, the one drawn last first: an insertion sort, which sorts in place.
  i = 0
  while i < count
    level = placed[i].level
    at = i
    while at > 0 && placed[order[at - 1]].level <= level
      order[at] = order[at - 1]
      at -= 1
    end
    order[at] = i
    i += 1
  end

  numbers = @rg_take_numbers
  taking = 0
  k = 0
  while k < count
    sprite = placed[order[k]]
    image = sprite.image
    pieces = rg_screen_image_pieces_list(image)
    start = rg_screen_image_pieces_start(image)
    piece = 0
    while piece < pieces[start]
      listed = start + 1 + (RG_PIECE_NUMBERS * piece)
      left = sprite.x + pieces[listed]
      top = sprite.y + pieces[listed + 1]
      width = pieces[listed + 2]
      height = pieces[listed + 3]
      if rg_piece_takes_entry?(left, top, width, height)
        @rg_take_sprite[taking] = sprite
        at = 5 * taking
        numbers[at] = piece
        numbers[at + 1] = left
        numbers[at + 2] = top
        numbers[at + 3] = width
        numbers[at + 4] = height
        taking += 1
      end
      piece += 1
    end
    k += 1
  end

  @rg_places_taken = taking
  heads = @rg_line_head
  tails = @rg_line_tail
  heads.fill(-1)
  tails.fill(-1)
  nodes = 0
  entry = 0
  while entry < taking
    at = 5 * entry
    left = numbers[at + 1]
    top = numbers[at + 2]
    width = numbers[at + 3]
    height = numbers[at + 4]
    if rg_piece_on_screen?(left, top, width, height)
      in_table = RG_SPRITE_PIECES_A_SCREEN == 0 ||
                 (RG_SPRITE_TABLE_FROM_BACK ? entry >= taking - RG_SPRITE_PIECES_A_SCREEN : entry < RG_SPRITE_PIECES_A_SCREEN)
      line = top < 0 ? 0 : top
      past = top + height
      past = RG_SCREEN_HEIGHT if past > RG_SCREEN_HEIGHT
      while line < past
        if in_table
          @rg_node_take[nodes] = entry
          @rg_node_next[nodes] = -1
          @rg_node_from[nodes] = width
          if heads[line] < 0
            heads[line] = nodes
          else
            @rg_node_next[tails[line]] = nodes
          end
          tails[line] = nodes
          nodes += 1
        else
          rg_note_cut(@rg_take_sprite[entry], line, numbers[at], 0)
        end
        line += 1
      end
    end
    entry += 1
  end
  return rg_trim_cuts(placed) if RG_SPRITE_PIECES_A_LINE == 0

  kept = @rg_line_kept
  line = 0
  while line < RG_SCREEN_HEIGHT
    kept_count = 0
    node = heads[line]
    while node >= 0
      if kept_count < RG_SPRITE_PIECES_A_LINE
        kept[kept_count] = node
        kept_count += 1
      else
        take = @rg_node_take[node]
        rg_note_cut(@rg_take_sprite[take], line, numbers[5 * take], 0)
      end
      node = @rg_node_next[node]
    end
    rg_limit_slivers(kept_count) if RG_SPRITE_SLIVERS_A_LINE != 0
    rg_limit_pixels(kept_count) if RG_SPRITE_PIXELS_A_LINE != 0
    i = 0
    while i < kept_count
      node = kept[i]
      take = @rg_node_take[node]
      from = @rg_node_from[node]
      rg_note_cut(@rg_take_sprite[take], line, numbers[5 * take], from) if from < numbers[(5 * take) + 3]
      i += 1
    end
    line += 1
  end
  rg_trim_cuts(placed)
end

# SpriteLines.left_out_at?: left out where a piece covering it is left out of the line from that
# column, and no piece drawn there covers it.
def rg_left_out_at?(placed, col, row, line)
  pieces = rg_screen_image_pieces_list(placed.image)
  start = rg_screen_image_pieces_start(placed.image)
  cuts = placed.cuts
  covered = false
  piece = 0
  while piece < pieces[start]
    listed = start + 1 + (RG_PIECE_NUMBERS * piece)
    across = pieces[listed]
    down = pieces[listed + 1]
    if col >= across && col < across + pieces[listed + 2] && row >= down && row < down + pieces[listed + 3]
      cut = 0
      cut += 3 until cut >= cuts.length || (cuts[cut] == line && cuts[cut + 1] == piece && col - across >= cuts[cut + 2])
      return false if cut >= cuts.length

      covered = true
    end
    piece += 1
  end
  covered
end

# Reference#blit_image with a sprite's slices left out.
def rg_blit_with_slices_left_out(placed)
  art, start, width, height, colors = rg_picture_of(placed.image)
  height.times do |row|
    line = placed.y + row
    width.times do |col|
      color = art[start + (row * width) + col]
      color = art[colors + color] if colors && color != RG_NOT_DRAWN
      rg_set_pixel(placed.x + col, line, color) if color != RG_NOT_DRAWN && !rg_left_out_at?(placed, col, row, line)
    end
  end
end

# Reference#draw_object and #paint_snapshot_object
def rg_draw_placed(placed)
  if placed.turned
    rg_blit_image_turned(placed.image, placed.x, placed.y, placed.angle, placed.size, placed.resizes)
  elsif placed.cuts
    rg_blit_with_slices_left_out(placed)
  else
    rg_blit_image(placed.image, placed.x, placed.y)
  end
end

# Rows with more sprites than the console draws, and a sprite table with too few places for them,
# are told to whoever plays the game live (@rg_crowd_watch, handed the words). A pass in which
# nothing is left out costs one look at each sprite. A crowd is looked over once for each set of
# names that lose pieces, so a row that stays crowded costs nothing more, and past the most crowds
# a play tells (CrowdedRows::MOST_TOLD) nothing is looked over. A run with nobody at the controls
# (@rg_crowd_every_pass) looks on every pass instead, and tells a fuller row of names told already.
def rg_tell_crowded_rows(placed)
  names = 0
  at = 0
  while at < placed.length
    sprite = placed[at]
    names |= 1 << RG_SPRITE_WORD_OF[sprite.sprite] if sprite.cuts
    at += 1
  end
  return if names == 0

  @rg_crowd_pass = (@rg_crowd_pass || 0) + 1
  @rg_crowds_told ||= []
  return if @rg_crowds_told.length > VBlank::IR::Backends::CrowdedRows::MOST_TOLD

  # A tape or a script may end on the first pass that shows a loss, so it cannot wait to look.
  return rg_tell_new_crowds(placed) if @rg_crowd_every_pass

  again = (@rg_crowd_look_again ||= {})[names]
  return if again && (again < 0 || @rg_crowd_pass < again)

  @rg_crowd_look_again[names] = rg_tell_new_crowds(placed) ? -1 : @rg_crowd_pass + RG_CROWD_LOOK_AGAIN_PASSES
end

# Reference#crowded_row_messages: a message for a full sprite table that loses pieces, then one for
# each crowd of the pass that is not within one told already, the fullest first, so the rows of one
# crowd that hold fewer of its things are not told again. Returns whether anything was lost that a
# player would see.
def rg_tell_new_crowds(placed)
  # The sprite layer is off while a painted screen is up in a game with screens drawn from tiles.
  return false if rg_sprite_layer_hidden?

  limit = RgLineLimit.new(RG_SPRITE_PIECES_A_LINE, (RG_SPRITE_SLIVERS_A_LINE if RG_SPRITE_SLIVERS_A_LINE != 0),
                          (RG_SPRITE_PIXELS_A_LINE if RG_SPRITE_PIXELS_A_LINE != 0))
  lines = []
  placed.each { |sprite| 0.step((sprite.cuts&.length || 0) - 1, 3) { |at| lines << sprite.cuts[at] } }
  rows = RG_SPRITE_PIECES_A_LINE == 0 ? [] : lines.uniq.sort.filter_map { |line| rg_crowded_row(placed, line, limit) }
  over = RG_SPRITE_PIECES_A_SCREEN != 0 && @rg_places_taken > RG_SPRITE_PIECES_A_SCREEN
  return false if !over && rows.all? { |row| row.losing.empty? }

  # Looking on every pass, a row told already is dropped before its pixels are asked about.
  rows = rows.reject { |row| rg_row_told?(row, placed, limit) } if @rg_crowd_every_pass

  # Built only for a pixel that is left out with nothing in front of it (#rg_seen_missing?).
  pictures = []
  table_lost = over && rg_tell_full_table(placed, pictures)
  free = RG_SPRITE_PIECES_A_SCREEN == 0 || over ? 0 : RG_SPRITE_PIECES_A_SCREEN - @rg_places_taken
  lost = rows.filter_map do |row|
    losing = row.losing.select { |at| rg_seen_missing?(placed, at, row.line, pictures) }
    next if losing.empty?

    choices = row.taken.to_h do |at, taken|
      alike = placed.count { |one| one.image == placed[at].image }
      [at, rg_sprite_choices(placed[at], taken, alike)]
    end
    row.with(losing: losing).with_mends(choices, limit, free).named { |at| RG_SPRITE_WORDS[RG_SPRITE_WORD_OF[placed[at].sprite]] }
  end
  most = VBlank::IR::Backends::CrowdedRows::MOST_TOLD + 1
  VBlank::IR::Backends::CrowdedRows.untold(lost, @rg_crowds_told, most: most, fuller_limit: (limit if @rg_crowd_every_pass)).each do |row|
    rg_tell_crowd(VBlank::IR::Backends::CrowdedRows.message(row, limit: limit, console_title: RG_CONSOLE_TITLE,
                                                                 whole_squares: RG_WHOLE_SQUARE_SPRITE_WORDS))
  end
  table_lost || !lost.empty?
end

# Is +row+, its sprites known by their places in +placed+, told by a crowd the run has told?
def rg_row_told?(row, placed, limit)
  named = row.named { |at| RG_SPRITE_WORDS[RG_SPRITE_WORD_OF[placed[at].sprite]] }
  @rg_crowds_told.any? { |one| one.covers?(named, limit) }
end

# Hands +words+ on, or past the most crowds a play tells, that there are more.
def rg_tell_crowd(words)
  @rg_crowd_telling ||= VBlank::IR::Backends::CrowdedRows::Telling.new(->(said) { @rg_crowd_watch.crowded_row(said) })
  @rg_crowd_telling.tell(words)
end

def rg_sprite_layer_hidden?
  rg_painted_screen? && @rg_game_picture_sizes[RG_SIZE_SPRITES_OVER_PICTURE] == 0 &&
    @rg_game_picture_sizes[RG_SIZE_SCREEN_KINDS_CHANGE] != 0
end

# Reference#table_messages. A set of names is told once.
def rg_tell_full_table(placed, pictures)
  taking = @rg_places_taken
  held = RG_SPRITE_PIECES_A_SCREEN
  dropped = RG_SPRITE_TABLE_FROM_BACK ? (0...(taking - held)) : (held...taking)
  at_of = {}.compare_by_identity
  placed.each_with_index { |sprite, at| at_of[sprite] = at }
  losing = dropped.filter_map do |entry|
    at = at_of[@rg_take_sprite[entry]]
    top = @rg_take_numbers[(5 * entry) + 2]
    height = @rg_take_numbers[(5 * entry) + 4]
    lines = [top, 0].max...[top + height, RG_SCREEN_HEIGHT].min
    at if lines.any? { |line| rg_seen_missing?(placed, at, line, pictures) }
  end
  return false if losing.empty?

  names = losing.uniq.map { |at| RG_SPRITE_WORDS[RG_SPRITE_WORD_OF[placed[at].sprite]] }.uniq
  unless @rg_full_table_told&.include?(names)
    (@rg_full_table_told ||= []) << names
    rg_tell_crowd(VBlank::IR::Backends::CrowdedRows.table_message(taken: taking, most: held, losing: names,
                                                                  console_title: RG_CONSOLE_TITLE,
                                                                  fewer_pieces: placed.length <= held))
  end
  true
end

# The row +line+ as #rg_mark_slices_left_out listed it (CrowdedRows::Row), its sprites by their
# places in +placed+ and those that lose drawn pixels there, or nil where it is not past the
# console's limit.
def rg_crowded_row(placed, line, limit)
  at_of = {}.compare_by_identity
  placed.each_with_index { |sprite, at| at_of[sprite] = at }
  taken = {}
  losing = []
  node = @rg_line_head[line]
  while node >= 0
    take = @rg_node_take[node]
    sprite = @rg_take_sprite[take]
    at = at_of[sprite]
    left = @rg_take_numbers[(5 * take) + 1]
    piece = VBlank::IR::Backends::CrowdedRows::Taken.of_piece(left, @rg_take_numbers[(5 * take) + 3], RG_SCREEN_WIDTH)
    taken[at] = taken.key?(at) ? taken[at] + piece : piece
    losing << at if !losing.include?(at) && rg_loses_drawn_pixel?(sprite, line)
    node = @rg_node_next[node]
  end
  row = VBlank::IR::Backends::CrowdedRows::Row.new(line: line, taken: taken, losing: losing)
  row if row.past(limit)
end

# Is a drawn pixel of +placed+ on the screen row +line+ one of those left out?
def rg_loses_drawn_pixel?(placed, line)
  return false if !placed.cuts || placed.turned

  width = rg_picture_of(placed.image)[2]
  width.times.any? do |col|
    rg_drawn_at?(placed, col, line - placed.y) && rg_on_screen?(placed.x + col, line) && rg_left_out_at?(placed, col, line - placed.y, line)
  end
end

# Is the picture of +placed+ drawn at (+col+, +row+) of it?
def rg_drawn_at?(placed, col, row)
  art, start, width, height, colors = rg_picture_of(placed.image)
  return false unless col >= 0 && col < width && row >= 0 && row < height

  color = art[start + (row * width) + col]
  color = art[colors + color] if colors && color != RG_NOT_DRAWN
  color != RG_NOT_DRAWN
end

# Reference#seen_missing?: does the sprite at +at+ of +placed+ miss a pixel of the screen row
# +line+ that a player would see: one it draws and the console leaves out, with none in front of it
# in the sprite table, where +pictures+ differ? They are built into +pictures+ when first asked.
def rg_seen_missing?(placed, at, line, pictures)
  sprite = placed[at]
  return false if !sprite.cuts || sprite.turned

  order = @rg_slice_order
  front = []
  k = 0
  while order[k] != at
    front << placed[order[k]]
    k += 1
  end
  rg_picture_of(sprite.image)[2].times.any? do |col|
    x = sprite.x + col
    next false unless rg_on_screen?(x, line) && rg_drawn_at?(sprite, col, line - sprite.y) &&
                      rg_left_out_at?(sprite, col, line - sprite.y, line)
    next false if front.any? { |one| !one.turned && rg_drawn_at?(one, x - one.x, line - one.y) }

    pictures.concat(rg_pictures_with_and_without_cuts(placed)) if pictures.empty?
    cell = (line * RG_SCREEN_WIDTH) + x
    rg_cell_shown?(x, line) && rg_shown_as(pictures[0][cell], x, line) != rg_shown_as(pictures[1][cell], x, line)
  end
end

# Framebuffer#cell_shown?: a painted screen shown in blocks reads one cell of each.
def rg_cell_shown?(x, y)
  block = rg_painted_screen? ? rg_hook_block_size : 1
  block == 1 || ((x % block).zero? && (y % block).zero?)
end

# Framebuffer#shown_as: what the screen shows at (x, y) where the cell it reads there holds +color+,
# under the fade or tint and the light in force and at the console's colour depth. Unlike the
# interpreter's, it answers as for a screen switched on: the run looks a crowd over before the
# first frame is up.
def rg_shown_as(color, x, y)
  return 0 if y < RG_SHOWN_FIRST_ROW || y >= RG_SHOWN_PAST_ROW

  [rg_hook_fade_filter, rg_hook_dim_filter].each do |filter|
    color = filter.table[color] if filter && rg_filter_reaches?(filter, x, y)
  end
  RG_COLOR_BITS >= 5 ? color : rg_kept_color(color)
end

# Does a fade's or the light's +filter+ change the pixel at (x, y)?
def rg_filter_reaches?(filter, x, y)
  return true if filter.everywhere

  from, to, inverted = filter.rows[y]
  inverted != (x >= from && x < to)
end

# Reference#compared_pictures, of the sprites on screen now, built whole.
def rg_pictures_with_and_without_cuts(placed)
  whole = placed.map { |sprite| sprite.dup.tap { |one| one.cuts = nil } }
  [rg_picture_with_sprites(placed), rg_picture_with_sprites(whole)]
end

# The picture built apart from the one being drawn, with +sprites+ for the sprites on it.
def rg_picture_with_sprites(sprites)
  return rg_painted_picture_with(sprites) if rg_painted_screen? && @rg_game_picture_sizes[RG_SIZE_SPRITES_OVER_PICTURE] != 0

  # The painting of backgrounds writes to the picture drawn into, so both of its names are this one.
  kept = [@rg_sprite_layer, @rg_target, @rg_area, @rg_repaints_painted, @rg_picture_touched, @rg_pixels, @rg_picture_mixes]
  without_sprites = @rg_picture_without_sprites.dup if rg_sprites_seen_through?
  picture = Array.new(RG_SCREEN_CELLS, 0)
  @rg_sprite_layer = sprites
  @rg_target = @rg_pixels = picture
  @rg_picture_mixes = RgMixes.new
  @rg_area = RgArea.new(false, 0, 0, 0, 0)
  begin
    rg_repaint_view
  ensure
    @rg_sprite_layer, @rg_target, @rg_area, @rg_repaints_painted, @rg_picture_touched, @rg_pixels, @rg_picture_mixes = kept
    @rg_picture_without_sprites.replace(without_sprites) if without_sprites
  end
  picture
end

# The same for sprites over a picture the game painted: they are a layer in front of it.
def rg_painted_picture_with(sprites)
  layer = Array.new(RG_SCREEN_CELLS)
  rg_paint_onto_plain_layer(layer)
  begin
    sprites.each { |placed| rg_draw_placed(placed) }
  ensure
    rg_paint_onto_plain_layer(nil)
  end
  layer.each_with_index.map { |color, at| color || @rg_pixels[at] }
end

# Reference#sprite_choices
def rg_sprite_choices(placed, taken, alike)
  width, height = rg_picture_of(placed.image)[2, 2]
  places = rg_screen_image_pieces_list(placed.image)[rg_screen_image_pieces_start(placed.image)]
  stays = RG_STILL_SPRITE_NUMBERS.include?(placed.sprite) && placed.x % 8 == 0 && placed.y % 8 == 0
  VBlank::IR::Backends::CrowdedRows::Choices.of(taken, picture: placed.image, alike: alike,
                                                       left: placed.x, width: width, height: height, places: places,
                                                       sides_only: rg_drawn_at_sides_only?(placed), stays_put: stays,
                                                       screen_width: RG_SCREEN_WIDTH, tallest: RG_TALLEST_SPRITE_PIECE)
end

# Does the picture of +placed+ draw in no column but its first and last eight?
def rg_drawn_at_sides_only?(placed)
  width, height = rg_picture_of(placed.image)[2, 2]
  (0...height).none? { |row| (8...(width - 8)).any? { |col| rg_drawn_at?(placed, col, row) } }
end

# Reference#scene_framebuffer: the backdrop, and every background showing stamped over it
# (rg_hook_stamp_scenery). It is a picture of its own, so an area the game's drawing is held to
# does not hold this.
def rg_keep_scenery
  return if @rg_scenery_kept

  outer = @rg_area
  @rg_area = RgArea.new(false, 0, 0, 0, 0)
  @rg_target = @rg_scenery
  rg_clear_to(@rg_backdrop)
  rg_hook_stamp_scenery
  @rg_target = @rg_pixels
  @rg_area = outer
  @rg_scenery_kept = true
end

# The start of Reference#exec_present_objects. A game that draws its sprites straight onto the
# picture has the scenery under them kept from here, as the interpreter does.
def rg_objects_begin
  @rg_drawing = []
  rg_keep_scenery unless rg_rebuilt_whole?
end

def rg_fault_unless_sprite(sprite)
  return if sprite >= 0 && sprite < RG_MAX_SPRITES

  rg_fault("sprite number #{sprite} is not one of the #{RG_MAX_SPRITES} there is room for")
end

# Framebuffer#put_back_cell: the scenery's cell at (x, y) put back on the picture, a mix kept as one
# so that a tint still reaches both its sides.
def rg_put_back_cell(x, y)
  at = (y * RG_SCREEN_WIDTH) + x
  rg_set_pixel(x, y, @rg_scenery[at])
  kept = rg_mixes_of(@rg_target)
  return if !kept || !rg_paintable?(x, y) || @rg_scenery_mixes.is_mixed[at] == 0

  kept.is_mixed[at] = 1
  kept.tops[at] = @rg_scenery_mixes.tops[at]
  kept.unders[at] = @rg_scenery_mixes.unders[at]
end

# Reference#restore_patch: the scenery put back over a patch of the picture.
def rg_restore_patch(left, top, width, height)
  height.times do |row|
    width.times do |col|
      x = left + col
      y = top + row
      rg_put_back_cell(x, y) if rg_on_screen?(x, y)
    end
  end
end

# The same over a turned sprite's patch, each row on the screen row the display counts it at.
def rg_restore_turned_patch(left, top, width, height)
  height.times do |row|
    line = rg_turned_box_line(top, row)
    rg_restore_patch(left, line, width, 1) if line >= 0
  end
end

# Forgets where a sprite was last drawn straight onto the picture, and hands that place over for
# the scenery to be put back there; nil when it is not on the picture.
def rg_forget_drawn_place(sprite)
  rg_fault_unless_sprite(sprite)
  place = @rg_last_drawn[sprite]
  @rg_last_drawn[sprite] = nil
  place
end

# Reference#restore_scene_rect: the scenery put back where this sprite was last drawn, over the
# box every one of its pictures fits in, +width+ by +height+ (SpriteCut.canvas_of).
def rg_object_take_off(sprite, width, height)
  place = rg_forget_drawn_place(sprite)
  return unless place

  x, y = place
  rg_restore_patch(x, y, width, height)
end

# Reference#restore_scene_rect and #transformed_footprint, for a sprite that turns or resizes. The
# patch has to hold the picture at whatever angle and size it was last drawn. One that only turns
# reaches no further from its middle than half its own diagonal, so a square that wide does; one
# that +resizes+ has no bound short of the whole box the display gives it, twice the picture each
# way. Each row is put back on the screen row it was drawn on.
def rg_object_take_off_turned(sprite, image, resizes)
  place = rg_forget_drawn_place(sprite)
  return unless place

  x, y = place
  _, _, width, height = rg_picture_of(image)
  middle_x = x + (width / 2)
  middle_y = y + (height / 2)
  return rg_restore_turned_patch(middle_x - width, middle_y - height, width * 2, height * 2) if resizes != 0

  side = Integer.sqrt((width * width) + (height * height)) + 2
  rg_restore_turned_patch(middle_x - (side / 2), middle_y - (side / 2), side, side)
end

# One more sprite on screen this frame.
def rg_add_placed(placed)
  rg_fault_unless_sprite(placed.sprite)
  rg_fault("more than #{RG_MAX_SPRITES} sprites on screen at once") if @rg_drawing.length >= RG_MAX_SPRITES
  @rg_drawing << placed
end

def rg_objects_add(sprite, image, x, y, level, see_through, fade_place)
  rg_add_placed(RgPlaced.new(sprite, image, x, y, level, see_through, fade_place, false, 0, 0, 0))
end

def rg_objects_add_turned(sprite, image, x, y, level, see_through, fade_place, angle, size, resizes)
  rg_add_placed(RgPlaced.new(sprite, image, x, y, level, see_through, fade_place, true, angle, size, resizes))
end

# The rest of Reference#exec_present_objects. On a picture that is rebuilt whole, the sprites on
# screen now are kept (#snapshot_object_layer) and the rebuild is owed, unless they are the sprites,
# in the same places, that the last rebuild painted: the interpreter builds it every time, and this
# only when something moved. On one that is not rebuilt whole, each is drawn where it is now, and
# where that was is remembered for taking it off again. Kept whichever way the picture is made: a
# scene taking over later in this pass builds the picture again from it.
def rg_objects_end
  rg_mark_slices_left_out(@rg_drawing)
  rg_tell_crowded_rows(@rg_drawing) if @rg_crowd_watch
  kept = @rg_sprite_layer
  @rg_sprite_layer = @rg_drawing.dup
  # Reference#show_objects_over_picture: in the layer in front of a painted picture, never into it.
  if rg_painted_screen? && @rg_game_picture_sizes[RG_SIZE_SPRITES_OVER_PICTURE] != 0
    @rg_over_picture = Array.new(RG_SCREEN_CELLS)
    rg_paint_onto_plain_layer(@rg_over_picture)
    @rg_drawing.each { |placed| rg_draw_placed(placed) }
    rg_paint_onto_plain_layer(nil)
    @rg_over_picture = nil if @rg_drawing.empty?
    return
  end
  if rg_rebuilt_whole?
    return rg_skip_repaint if @rg_drawing == kept

    return rg_request_repaint
  end
  # The sprite layer is off while a painted screen is up in a game with screens drawn from tiles.
  return if rg_painted_screen? && @rg_game_picture_sizes[RG_SIZE_SCREEN_KINDS_CHANGE] != 0

  @rg_drawing.each do |placed|
    rg_mix_as_sprite(placed)
    rg_draw_placed(placed)
    rg_mix_nothing
    rg_note_drawn_place(placed.sprite, placed.x, placed.y)
  end
end

# Where +sprite+ was last drawn straight onto the picture: its pair kept from pass to pass
# (@rg_drawn_spots), written in place, so drawing a sprite makes no new object. The pair is read
# once it is handed over (#rg_forget_drawn_place) and before the sprite is drawn again.
def rg_note_drawn_place(sprite, x, y)
  spot = (@rg_drawn_spots ||= Array.new(RG_MAX_SPRITES))[sprite] ||= [0, 0]
  spot[0] = x
  spot[1] = y
  @rg_last_drawn[sprite] = spot
end

# Which of a row of +count+ things the number +said+ names, read the way the interpreter reads a
# Ruby array: a number below nought counts back from the last. RG_NO_PLACE when it still names
# none, which is where the interpreter stops with an error.
def rg_place_named(said, count)
  place = said < 0 ? said + count : said
  place >= 0 && place < count ? place : RG_NO_PLACE
end

# Reference#names_in_draw_order: the sprite of a run that the order list names next.
def rg_place_in_ordered_run(said, count)
  place = rg_place_named(said, count)
  rg_fault("a draw order names sprite #{said} of the #{count} it puts in order") if place == RG_NO_PLACE
  place
end

# Reference#collision_sprite: the picture a sprite is showing.
def rg_pose_image(poses, count, pose)
  place = rg_place_named(pose, count)
  rg_fault("a sprite is showing picture #{pose} of its #{count}") if place == RG_NO_PLACE
  poses[place]
end

# Reference#pixels_overlap?: do two sprites' drawn pixels touch? Only the rectangle where the two
# boxes overlap is walked.
def rg_pixels_overlap(a_image, a_x, a_y, b_image, b_x, b_y)
  a_art, a_start, a_width, a_height = rg_picture_of(a_image)
  b_art, b_start, b_width, b_height = rg_picture_of(b_image)
  left = a_x > b_x ? a_x : b_x
  top = a_y > b_y ? a_y : b_y
  right = [a_x + a_width, b_x + b_width].min
  bottom = [a_y + a_height, b_y + b_height].min
  (top...bottom).each do |y|
    (left...right).each do |x|
      next if a_art[a_start + ((y - a_y) * a_width) + (x - a_x)] == RG_NOT_DRAWN
      return 1 if b_art[b_start + ((y - b_y) * b_width) + (x - b_x)] != RG_NOT_DRAWN
    end
  end
  0
end

# --- a sprite in blocks (Reference::SpriteBlocks, which holds the rule and says why) ---
#
# The blocks are fixed to the screen, as a background's are. What differs is where a block takes
# its color from, because a sprite is a small box and a block need not start inside it.

# SpriteBlocks#block_start and #round_up: where the block a column or row is in starts, and the end
# of the block an edge falls in.
def rg_block_start(at) = at - (at % @rg_sprite_block)
def rg_block_end(edge) = -((-edge) / @rg_sprite_block) * @rg_sprite_block

# Reference#picture_reader: what a picture shows at a column and row of itself, or RG_NOT_DRAWN
# where it is see-through and anywhere outside it.
def rg_picture_color(picture, col, row)
  art, start, width, height, colors = picture
  return RG_NOT_DRAWN if col < 0 || col >= width || row < 0 || row >= height

  color = art[start + (row * width) + col]
  colors && color != RG_NOT_DRAWN ? art[colors + color] : color
end

# SpriteBlocks#paint_box: one box of a sprite whose picture's corner is at (x, y), the box's own
# corner at (left, top) on the screen. A block that starts left of the box or above it shows the
# box's first column or row; the last block across is drawn whole, past the box's right edge;
# nothing is drawn past its bottom edge.
def rg_paint_box_in_blocks(picture, x, y, left, top, width, height)
  first_row = top > 0 ? top : 0
  past_row = top + height < RG_SCREEN_HEIGHT ? top + height : RG_SCREEN_HEIGHT
  first_col = left > 0 ? left : 0
  past_col = rg_block_end(left + width)
  past_col = RG_SCREEN_WIDTH if past_col > RG_SCREEN_WIDTH
  (first_row...past_row).each do |py|
    from_y = rg_clamp_wide(rg_block_start(py), top, top + height - 1)
    (first_col...past_col).each do |px|
      color = rg_picture_color(picture, rg_clamp_wide(rg_block_start(px), left, left + width - 1) - x, from_y - y)
      rg_set_pixel(px, py, color) if color != RG_NOT_DRAWN
    end
  end
end

# SpriteBlocks#paint_upright: a sprite that stands upright, a box at a time, back to front, so where
# one box's last block runs over the next the one in front wins. The boxes are the ones listed for
# the picture it shows (@rg_game_sprite_boxes).
def rg_paint_upright_in_blocks(placed)
  listed = @rg_game_sprite_blocks[placed.sprite]
  pictures = @rg_game_sprite_boxes[listed]
  listed += 1
  showing = @rg_game_image_pictures[placed.image]
  pictures.times do
    name = @rg_game_sprite_boxes[listed]
    boxes = @rg_game_sprite_boxes[listed + 1]
    box = listed + 2
    listed = box + (4 * boxes)
    next if name != showing

    picture = rg_picture_of(placed.image)
    (boxes - 1).downto(0) do |b|
      at = box + (4 * b)
      rg_paint_box_in_blocks(picture, placed.x, placed.y, placed.x + @rg_game_sprite_boxes[at],
                             placed.y + @rg_game_sprite_boxes[at + 1], @rg_game_sprite_boxes[at + 2],
                             @rg_game_sprite_boxes[at + 3])
    end
    return
  end
  rg_fault("sprite #{placed.sprite} is shown in blocks and has no boxes for the picture it shows")
end

# SpriteBlocks#turned_row: the row of its box a turned sprite shows on screen row +py+, which is the
# row at the top of the block, held to the box's first row when the block began above it, worked
# out as the display counts, in lines that come round.
def rg_turned_row(py, top, height)
  first = top % RG_TURNED_BOX_LINES
  past = first + height
  line = rg_block_start(py)
  line = first if line < first && first < RG_SCREEN_HEIGHT
  line = past - 1 if line >= past % RG_TURNED_BOX_LINES
  (line - first) % RG_TURNED_BOX_LINES
end

# SpriteBlocks#paint_turned: a sprite that turns or resizes, drawn in a box twice its picture's size
# about the picture's middle. A block that starts left of the box shows what the turned picture
# would show one column before the box begins; one that starts above it shows the box's first row;
# and the last block across is drawn whole.
def rg_paint_turned_in_blocks(placed)
  picture = rg_picture_of(placed.image)
  width = picture[2]
  height = picture[3]
  one_th = @rg_game_turn_rules[1]
  turn_cos, turn_sin = rg_affine_matrix(placed.angle % 360, placed.size)
  left = placed.x - (width / 2)
  top = placed.y - (height / 2)
  first_col = left > 0 ? left : 0
  past_col = rg_block_end(left + (width * 2))
  past_col = RG_SCREEN_WIDTH if past_col > RG_SCREEN_WIDTH
  return unless rg_turned_box_on_screen?(top, width, height, placed.resizes)

  (height * 2).times do |iy|
    py = rg_turned_box_line(top, iy)
    next if py < 0

    dy = rg_turned_row(py, top, height * 2) - height
    (first_col...past_col).each do |px|
      start = rg_block_start(px)
      dx = (start >= left ? start : left - 1) - left - width
      color = rg_picture_color(picture, (((turn_cos * dx) + (turn_sin * dy)) / one_th) + (width / 2),
                               (((-turn_sin * dx) + (turn_cos * dy)) / one_th) + (height / 2))
      rg_set_pixel(px, py, color) if color != RG_NOT_DRAWN
    end
  end
end

# Reference#paint_snapshot_object: one of the sprites kept for a rebuild is drawn in blocks while the
# picture is shown in them (rg_hook_block_size), unless the game leaves it as drawn.
def rg_paint_kept_sprite(placed)
  block = rg_hook_block_size
  if block == 1 || @rg_game_sprite_blocks[placed.sprite] == RG_NOT_IN_BLOCKS
    rg_draw_placed(placed)
    return
  end

  @rg_sprite_block = block
  if placed.turned
    rg_paint_turned_in_blocks(placed)
  else
    rg_paint_upright_in_blocks(placed)
  end
end

# --- the hooks it takes ---

# Reference#repaint_view, for sprites: the sprites kept for the rebuild that sit at this level, drawn
# after the level's scenery (this feature comes after the tiled one), each mixed and faded as its
# layer is.
def rg_sprites_paint_level(level)
  @rg_sprite_layer.each do |placed|
    next if placed.level != level

    rg_mix_as_sprite(placed)
    rg_fade_unless_left_as_drawn(placed.fade_place)
    rg_paint_kept_sprite(placed)
    # On the picture here now, so the next frame takes it off this place (Reference#repaint_view).
    rg_note_drawn_place(placed.sprite, placed.x, placed.y)
  end
end

# Reference#paint_sprites_in_front: rg_sprites.c's.
def rg_sprites_repaint_ending
  @rg_sprite_layer.each do |placed|
    next if @rg_game_sprites_in_front[placed.sprite].zero?

    rg_mix_as_sprite(placed)
    rg_fade_unless_left_as_drawn(placed.fade_place)
    rg_paint_kept_sprite(placed)
  end
end

# Reference#exec_screen: what was under each sprite went with the old screen, so nothing is put back
# over the new one. A console that places its sprites at the end of a pass takes them off after this.
def rg_sprites_screen_crossed(_new_kind)
  @rg_last_drawn.fill(nil)
  @rg_over_picture = nil
end

# Reference#sprites: what the game last put on screen, which stays as it was put from rg_objects_end
# until the next rg_objects_begin: how many, and each by its place among them as
# [whose it is, which picture it shows, x, y].
def rg_sprites_drawn_count = @rg_drawing.length

def rg_sprites_drawn_sprite(place)
  placed = @rg_drawing[place]
  [@rg_game_sprite_names[placed.sprite], @rg_game_image_pictures[placed.image], placed.x, placed.y]
end

# Framebuffer#shown and #pixel, with sprites over a painted screen: the layer in front, a colour or
# nil for each cell, while any sprite is in it.
def rg_sprites_front_layer = @rg_over_picture

# --- the state image (rg_sprites.c says what each field holds) ---

RG_MOST_SLICES_LEFT_OUT = 16_384 # rg_sprites.c's MAX_LEFT_OUT
RG_STATE_NOTHING_IN_FRONT = 0x8000 # rg_screen.c's RG_NOTHING_IN_FRONT, which this runtime keeps as nil

# "sprites": how many were last put on screen and how many are kept for a rebuild, and whether
# the layer over a painted picture is up.
RgSpritesFields = Data.define(:drawn, :kept, :over_picture_up)

# "sprites.drawing" and "sprites.kept", one a sprite: its number, picture, place and level, its
# turn, how many slices a crowded line leaves out of it, which follow in the field after, its
# see-through layer and its place for a placed fade.
RgPlacedSpriteFields = Data.define(:sprite, :image, :x, :y, :level, :turned, :angle, :size, :resizes, :cut_count,
                                   :see_through, :fade_place)

# The cuts field, one a slice left out: the line, the piece, and its first column left out.
RgCutFields = Data.define(:line, :piece, :from)

# "sprites.drawn_places", one for each sprite there is room for: whether it was last drawn straight
# onto the picture, and where.
RgDrawnSpriteFields = Data.define(:drawn, :x, :y)

def rg_placed_sprite_fields(placed)
  RgPlacedSpriteFields.new(sprite: placed.sprite, image: placed.image, x: placed.x, y: placed.y, level: placed.level,
                    turned: rg_state_flag(placed.turned), angle: placed.angle, size: placed.size,
                    resizes: rg_state_flag(placed.resizes), cut_count: placed.cuts ? placed.cuts.length / 3 : 0,
                    see_through: placed.see_through, fade_place: placed.fade_place)
end

# The +count+ sprites of +placed+ as field +name+, and the slices left out of them as +cuts_name+;
# gives back the sprites read, or +placed+ when writing. +cuts_before+ slices were read already
# for the other list.
def rg_visit_placed_objects(name, cuts_name, placed, count, cuts_before)
  placed_fields = rg_state_records(name, placed.map { |p| rg_placed_sprite_fields(p) }, RgPlacedSpriteFields, count)
  placed_fields.each do |fields|
    next if fields.sprite.between?(0, RG_MAX_SPRITES - 1) && fields.cut_count >= 0 &&
            fields.image.between?(0, @rg_game_picture_sizes[RG_SIZE_IMAGES] - 1)

    rg_state_refuse_damaged("a sprite names a sprite or a picture the game does not have")
  end
  cut_total = placed_fields.sum(&:cut_count)
  rg_state_refuse_damaged("more slices of sprites are left out than can be") if cut_total > RG_MOST_SLICES_LEFT_OUT - cuts_before
  cuts = rg_state_records(cuts_name, placed.flat_map { |p| (p.cuts || []).each_slice(3).map { |line, piece, from| RgCutFields.new(line, piece, from) } },
                          RgCutFields, cut_total)
  return placed unless rg_state_reading

  placed_fields.map do |fields|
    these = cuts.shift(fields.cut_count).flat_map { |cut| [cut.line, cut.piece, cut.from] }
    RgPlaced.new(fields.sprite, fields.image, fields.x, fields.y, fields.level, fields.see_through, fields.fade_place,
                 fields.turned != 0, fields.angle, fields.size, fields.resizes, these.empty? ? nil : these)
  end
end

# rg_hook_visit_state (rg_sprites.c's rg_sprites_visit_state).
def rg_sprites_visit_state
  counts = rg_state_record("sprites", RgSpritesFields.new(drawn: @rg_drawing.length, kept: @rg_sprite_layer.length,
                                                         over_picture_up: rg_state_flag(!@rg_over_picture.nil?)))
  unless counts.drawn.between?(0, RG_MAX_SPRITES) && counts.kept.between?(0, RG_MAX_SPRITES)
    rg_state_refuse_damaged("more sprites are on screen than there is room for")
  end
  @rg_drawing = rg_visit_placed_objects("sprites.drawing", "sprites.drawing.cuts", @rg_drawing, counts.drawn, 0)
  drawing_cuts = @rg_drawing.sum { |p| p.cuts ? p.cuts.length / 3 : 0 }
  @rg_sprite_layer = rg_visit_placed_objects("sprites.kept", "sprites.kept.cuts", @rg_sprite_layer, counts.kept, drawing_cuts)

  drawn_fields = @rg_last_drawn.map { |spot| spot ? RgDrawnSpriteFields.new(1, *spot) : RgDrawnSpriteFields.new(0, 0, 0) }
  drawn_fields = rg_state_records("sprites.drawn_places", drawn_fields, RgDrawnSpriteFields, RG_MAX_SPRITES)
  @rg_last_drawn = drawn_fields.map { |fields| fields.drawn != 0 ? [fields.x, fields.y] : nil }

  front = @rg_over_picture&.map { |color| color || RG_STATE_NOTHING_IN_FRONT } ||
          Array.new(RG_SCREEN_CELLS, RG_STATE_NOTHING_IN_FRONT)
  front = rg_state_numbers("sprites.over_picture", front)
  @rg_over_picture = (front.map { |color| color == RG_STATE_NOTHING_IN_FRONT ? nil : color } if counts.over_picture_up != 0)
end
