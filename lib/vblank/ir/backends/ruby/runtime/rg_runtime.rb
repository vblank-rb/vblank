# What the runtime promises the game — the buttons, the frames, the timers, the cartridge's clock,
# stopping — handed to the driver the game runs on where the machine matters. Nothing here knows
# whether there is a window: the driver is the methods named rg_driver_*, which the driver's own
# file gives the game's class (rg_headless.rb, the one with no window).

# Every button a program can name (IR::Buttons), a bit each, is RG_ONE_PLAYERS_BUTTONS, written
# ahead of the runtime (Computer::ConsoleNumbers). That is the same buttons on every console: a
# console with fewer has a build that refuses the ones it lacks before there is a game to play, so
# nothing here needs to know which console it is. Each connected player's buttons are a number of
# their own, in a list, the first player's first (IR::Buttons.masks).
RG_MAX_TIMERS = 32
RG_SECONDS_A_DAY = 86400
RG_UNDATED_FIRST_DAY = 10957 # 1 January 2000, in days from the start of 1970

# The readings of the clock, in IR::Clock::READINGS's order, which is the number the game asks by.
RG_CLOCK_HOUR = 0
RG_CLOCK_MINUTE = 1
RG_CLOCK_SECOND = 2
RG_CLOCK_YEAR = 3
RG_CLOCK_MONTH = 4
RG_CLOCK_DAY = 5
RG_CLOCK_WEEKDAY = 6
RG_CLOCK_PRESENT = 7
RG_CLOCK_SET = 8

# The holders every field below is kept in (rg_fields_make, which the build writes: see
# Ruby::FieldHolders), then each part of the runtime's state, then the game's own.
def initialize
  rg_fields_make
  rg_runtime_setup
  rg_screen_setup
  rg_sound_setup
  rg_save_setup
  rg_game_setup
end

def rg_runtime_setup
  @rg_held = [0]    # each connected player's buttons down now, a bit each
  @rg_seen = [0]    # ...and at the last frame boundary, to tell a press from a hold
  @rg_pressed = [0] # buttons that went down at the last frame boundary
  @rg_pulls = [0]   # how far the triggers are part pulled, above the buttons' bits (IR::Buttons.pull_shift)
  # One timer each (RgTimer), and the timers in the order each was first started, which is the
  # order the interpreter walks them in.
  @rg_timers = Array.new(RG_MAX_TIMERS) { RgTimer.new }
  @rg_timers_started = []
  @rg_ticking = -1
  @rg_walk_place = 0                           # where a boundary's walk through the timers is...
  @rg_walk_ticks_left = 0                      # ...and that timer's ticks still to answer
  @rg_handler_state = RG_HANDLER_NONE_STOPPED  # a handler stopped to wait, and whether its wait is over
  @rg_handler_waited = 0                       # whether the handler just run stopped
  @rg_frame_end_pending = 0                       # the walk is over: its frame ends at the next boundary
  # A console whose clock is always there (RG_CLOCK_ALWAYS_PRESENT) starts it, set, at a moment of its
  # own until a test names another (rg_clock_starts_at).
  @rg_clock_present = RG_CLOCK_ALWAYS_PRESENT ? 1 : 0
  @rg_clock_set = RG_CLOCK_ALWAYS_PRESENT ? 1 : 0
  @rg_clock_counts_frames = RG_CLOCK_ALWAYS_PRESENT ? 1 : 0 # moved on a frame at each boundary, rather than told the time
  @rg_clock_seconds = RG_CLOCK_ALWAYS_PRESENT ? RG_CLOCK_UNTOLD_SECONDS : 0 # the time now, as seconds from the start of 1970...
  @rg_clock_ticks = 0         # ...and the console's ticks into the next second
  @rg_clock_kept_days = 0
  @rg_clock_kept_seconds = 0
end

# --- the buttons ---

# A button counts as pressed on the one frame it goes down, however long it is then held — the
# edge the interpreter's read_buttons finds. A driver reports which are down at every frame boundary,
# as a list of one number per connected player (IR::Buttons.masks). The list never shortens: a
# player who is connected stays so, and one the driver leaves out holds nothing.
#
# The three lists are written over where they are, never made again: this runs every frame, and a
# long unpacking plays hundreds of thousands of frames, where new lists each frame were most of the
# objects it made. So held, seen and pressed must stay three different Arrays.
def rg_buttons_read(now)
  held = rg_players_buttons(now)
  seen = @rg_seen
  pressed = @rg_pressed
  player = 0
  while player < held.length
    buttons = held[player]
    pressed[player] = buttons & ~(seen[player] || 0)
    seen[player] = buttons
    player += 1
  end
end

# Down before the first frame boundary and not yet seen there, so the first boundary still finds
# them going down — the interpreter's hold, and the console's keys from power-on.
def rg_buttons_held_from_power_on(now)
  rg_players_buttons(now)
end

# +now+ as each player's buttons, written into the held list, which is kept at least as long as it was:
# the players connected already.
def rg_players_buttons(now)
  held = @rg_held
  pulls = @rg_pulls
  player = 0
  while player < now.length
    held[player] = now[player] & RG_ONE_PLAYERS_BUTTONS
    pulls[player] = now[player] & ~RG_ONE_PLAYERS_BUTTONS
    player += 1
  end
  while player < held.length
    held[player] = 0
    pulls[player] = 0
    player += 1
  end
  held
end

# A button's bit in +buttons+, or any of the first player's for -1. The buttons are numbered in
# IR::Buttons::NAMES's order.
def rg_button_down(buttons, button)
  return (buttons & RG_ONE_PLAYERS_BUTTONS) != 0 ? 1 : 0 if button < 0

  (buttons >> button) & 1
end

def rg_held(button) = rg_button_down(@rg_held[0], button)
def rg_pressed(button) = rg_button_down(@rg_pressed[0], button)

# Whether any of the buttons in +mask+ is down for +player+ (1 and up), or for any connected player
# for 0, for a test that names a player.
def rg_held_by(player, mask) = rg_any_down_by(@rg_held, player, mask)
def rg_pressed_by(player, mask) = rg_any_down_by(@rg_pressed, player, mask)

def rg_any_down_by(buttons, player, mask)
  return buttons.any? { |held| (held & mask) != 0 } ? 1 : 0 if player.zero?

  ((buttons[player - 1] || 0) & mask) != 0 ? 1 : 0
end

# How far a trigger is pulled: the part pull handed (seven bits from +shift+, nought for none), or all
# or nothing as the button is held (rg_runtime.c's rg_pulled).
def rg_pulled(button, shift, player)
  return 0 if player < 1 || player > RG_MOST_PLAYERS

  part = ((@rg_pulls[player - 1] || 0) >> shift) & ((1 << RG_PULL_BITS) - 1)
  return part unless part.zero?

  rg_button_down(@rg_held[player - 1] || 0, button) == 1 ? 100 : 0
end

# How many players are connected now: one for each number in the driver's list.
def rg_players_connected = @rg_held.length

# Which player the person at this machine is, from 1: the first unless a match gave another. It
# reaches only what the game draws (Builder#drawing_for_local_player).
def rg_local_player = @rg_local_player || 1

# The seed a match shared by several machines gives the game's random numbers, which the game
# adds to its own stream once it has set itself up (rg_game_mix_seed). Nought when it plays alone.
def rg_match_seed = @rg_match_seed || 0

# --- frames ---

# The frame the game drew has ended, whoever is driving and whether or not the run stops here. The
# game then hands the frame back (its routines are resumable, Computer::Resumable), and the driver
# takes the frame between calls of rg_game_pass (#rg_play_frames).
def rg_wait_vblank
  rg_screen_frame_ended
end

# Plays the game a frame at a time: rg_game_pass carries on from where it stopped and hands back 1
# while it waits for a frame, and the driver takes each frame between.
def rg_play_frames
  rg_driver_wait_vblank while rg_game_pass == 1
end

# A routine the runtime asked for an answer cannot wait for a frame: the answer is wanted now.
def rg_wait_vblank_while_answering
  rg_fault("the game waited for the screen while working out an answer the picture or a timer asked for")
end

# What every driver does as a frame begins, after deciding to play it, in the interpreter's order
# (Reference#advance_frame): the picture is switched on, the timers tick, and the frame ends
# (#rg_frame_ends) — or only as far as a timer's handler that stopped to wait, giving back 1 as
# nothing is shown yet, or only the end of the frame its walk began (#rg_frame_ends_late). 0 otherwise.
def rg_frame_begins
  if @rg_frame_end_pending == 1
    @rg_frame_end_pending = 0
    rg_frame_ends
    return 0
  end
  rg_screen_frame_started
  if @rg_handler_state == RG_HANDLER_NONE_STOPPED
    return 1 if rg_walk_timers == 1
  else
    rg_timers_frame_inside_wait
    @rg_handler_state = RG_HANDLER_WAIT_OVER
  end
  rg_frame_ends
  0
end

# The sound (the sound program's wakes before the blank, the game's own sound, the mix, then the tune,
# then every sounding note's shape), and then the frame is counted, which moves a clock started at a
# test's moment.
def rg_frame_ends
  rg_sound_frame
  rg_motor_frame
  rg_clock_frame
end

# --- the motor (Reference#exec_rumble, #step_motor) ---

# The cartridge's motor, kept as the native runtime keeps it (rg_runtime.c says how a pattern is
# read), on a console whose cartridge carries one. Nothing here shakes a gamepad yet.
def rg_rumble(frames, pattern)
  return unless RG_CONSOLE_RUMBLES

  @rg_rumble_left = frames.clamp(0, 0xFFFF)
  @rg_rumble_bits = pattern & 0xFF
end

def rg_motor_frame
  unless (@rg_rumble_left || 0).positive?
    @rg_motor_on = false
    return
  end

  @rg_rumble_bits = ((@rg_rumble_bits >> 1) | (@rg_rumble_bits << 7)) & 0xFF
  @rg_motor_on = @rg_rumble_bits.odd?
  @rg_rumble_left -= 1
end

def rg_motor_on = @rg_motor_on ? 1 : 0

# --- the state image (rg_state.rb) ---

# The most players the image has room for: the same sixteen the C runtime keeps.
RG_STATE_MOST_PLAYERS = 16

# +buttons+, one number a connected player, as a field of sixteen numbers, the unused ones nought;
# read back, it is given the length it had.
def rg_state_buttons(name, buttons)
  numbers = buttons + ([0] * (RG_STATE_MOST_PLAYERS - buttons.length))
  rg_state_numbers(name, numbers)
  numbers.first(buttons.length)
end

# Every timer as five numbers: started, running, its rate, its frames a second, and how far it has
# ticked. Then the order they were first started in: how many, and the timers' numbers, -1 for the
# places not used.
def rg_state_timers
  numbers = @rg_timers.flat_map do |timer|
    [timer.started ? 1 : 0, timer.running ? 1 : 0, timer.ticks_a_second, timer.frames_a_second, timer.parts]
  end
  rg_state_numbers("runtime.timers", numbers)
  @rg_timers.each_with_index do |timer, i|
    started, running, timer.ticks_a_second, timer.frames_a_second, timer.parts = numbers[i * 5, 5]
    timer.started = started != 0
    timer.running = running != 0
  end
  order = [@rg_timers_started.length, *Array.new(RG_MAX_TIMERS) { |i| @rg_timers_started.fetch(i, -1) }]
  rg_state_numbers("runtime.timers.order", order)
  @rg_timers_started = order[1, order[0]]
  walk = [@rg_walk_place, @rg_walk_ticks_left, @rg_handler_state, @rg_frame_end_pending]
  rg_state_numbers("runtime.timers.walk", walk)
  @rg_walk_place, @rg_walk_ticks_left, @rg_handler_state, @rg_frame_end_pending = walk
end

# The runtime's own fields, in Computer::StateFields's order.
def rg_runtime_visit_state
  held = rg_state_buttons("runtime.buttons.held", @rg_held)
  seen = rg_state_buttons("runtime.buttons.seen", @rg_seen)
  pressed = rg_state_buttons("runtime.buttons.pressed", @rg_pressed)
  connected = rg_state_number("runtime.players.connected", @rg_held.length)
  # An image read here is told how many players it has only after their buttons, so each list is cut
  # or filled out to that now.
  shaped = [held, seen, pressed].map { |buttons| Array.new(connected) { |player| buttons.fetch(player, 0) } }
  @rg_held, @rg_seen, @rg_pressed = shaped
  rg_state_timers
  clock = [@rg_clock_present, @rg_clock_set, @rg_clock_counts_frames, @rg_clock_seconds, @rg_clock_ticks,
           @rg_clock_kept_days, @rg_clock_kept_seconds]
  rg_state_numbers("runtime.clock", clock)
  @rg_clock_present, @rg_clock_set, @rg_clock_counts_frames, @rg_clock_seconds, @rg_clock_ticks,
    @rg_clock_kept_days, @rg_clock_kept_seconds = clock
  motor = [@rg_rumble_left || 0, @rg_rumble_bits || 0, @rg_motor_on ? 1 : 0]
  rg_state_numbers("runtime.motor", motor)
  @rg_rumble_left, @rg_rumble_bits = motor
  @rg_motor_on = motor[2] != 0
end

# --- stopping ---

# The game stopped on purpose (`halt`), which stops the motor too. The driver never comes back.
def rg_halt
  @rg_rumble_left = 0
  @rg_motor_on = false
  rg_driver_halt
end

# The game did something the interpreter refuses: says so in +message+, and stops. The driver
# never comes back.
def rg_fault(message) = rg_driver_fault(message)

# The game stops with +message+, the words the build kept for it (IR::Nodes::Stop).
def rg_stop(message, *numbers) = rg_fault(message.gsub("\u0001") { numbers.shift.to_s })

def rg_dump_variable(name, value) = rg_driver_dump_variable(name, value)
def rg_dump_list(list) = rg_driver_dump_list(list)

# --- the file the game is handed as it starts (the C runtime's rg_runtime.h says the rest) ---

# +bytes+, a String, is the file; until it is handed over there is none (@rg_start_file is nil).
def rg_start_file_hand(bytes)
  @rg_start_file = bytes.b
end

def rg_start_file_open(rules, missing, wrong_size, wrong_check)
  refusal = rg_start_file_refusal(@rg_start_file, rules, { missing: missing, wrong_size: wrong_size, wrong_check: wrong_check })
  rg_fault(refusal) if refusal
end

# How each way a table is kept (RG_TABLE_INT8...) reads its entries from the file, low byte first
# and high byte first.
# Must be shareable: a game made in a Ractor (a test's) cannot set a constant that is not.
RG_START_FILE_READS = Ractor.make_shareable([["c*", "C*", "s<*", "v*", "l<*"], ["c*", "C*", "s>*", "n*", "l>*"]])
RG_START_FILE_ENTRY_BYTES = [1, 1, 2, 2, 4].freeze

# A table of bytes the file fills is kept as bytes: an RgBytes (an RgSignedBytes for signed ones), a
# binary String whose table[i] gives a number, as an Array's does. An Array would keep each byte as a Ruby
# number of eight bytes, and a data pack's unpacking reads the whole of the player's copy into one
# such table: hundreds of megabytes, wanting gigabytes. An unsigned table's [] is getbyte itself, so
# a read costs what an Array's does.
class RgBytes < String
  def initialize(count) = super("\0".b * count)

  # The table holding +bytes+, a binary String, one entry a byte.
  def self.of(bytes) = allocate.replace(bytes)

  alias [] getbyte
  alias []= setbyte
end

class RgSignedBytes < RgBytes
  def [](index)
    byte = getbyte(index)
    byte && byte >= 0x80 ? byte - 0x100 : byte
  end
end

# The game's art and sound are kept as bytes too: its pictures' and tiles' pixels, its maps' cells,
# its songs' notes and its recordings' samples (Printer::KEPT_AS_BYTES), each a binary String in
# the width the table is kept in, low byte first. A game's art is millions of numbers, and Ruby's
# garbage collector, whenever it marks everything, reads every slot of every Array: held as Arrays
# they made each such collection several frames long. A String is one object, whose bytes the
# collector never reads. A read is a method of a few byte reads, several times what an Array's read
# costs once YJIT has compiled both, so the loop that reads the most of them, painting a
# background, reads a tile's pixels from an Array they are copied into (RgHalves#cached_at).
#
# Sixteen bits an entry, unsigned (a tile's pixel, RG_SEE_THROUGH being 0xFFFF). A write keeps the
# low sixteen bits, as the C's table does; a table is written only once the runtime has put an
# unfrozen copy in place of the game's (the start file filling pixels, a background's tiles
# following a list).
class RgHalves < String
  # The most entries #cached_at keeps: the pixels of more tiles than a screen of backgrounds shows
  # at once, few enough that the one Array holding them costs a collection little.
  MOST_CACHED = 262_144

  # The cached entries, run after run, in one Array (#cached_at says where each run starts).
  attr_reader :cache

  # The table holding +bytes+, a binary String, two bytes an entry.
  def self.of(bytes) = allocate.replace(bytes).start_cache

  # A copy (String#dup, before the runtime writes the game's table) has a cache of its own.
  def initialize_copy(other)
    super
    start_cache
  end

  def [](index)
    at = index << 1
    getbyte(at) | (getbyte(at + 1) << 8)
  end

  def []=(index, value)
    at = index << 1
    setbyte(at, value & 0xFF)
    setbyte(at + 1, (value >> 8) & 0xFF)
    forget_cached_entries unless @cached.empty?
  end

  # +count+ entries from +index+ on, as an Array of their numbers.
  def entries(index, count) = Array.new(count) { |i| self[index + i] }

  # Where in #cache the +count+ entries from +index+ on are, copied there the first time they are
  # asked for and kept until the table is written: a tile's pixels, read by the screen's loops as
  # an Array's. Emptied when it would hold more than MOST_CACHED, so a game showing ever more tiles
  # keeps no more than that.
  def cached_at(index, count)
    key = (index << 16) | count # a run is a tile's pixels, far fewer than 65536
    at = @cached[key]
    return at if at

    forget_cached_entries if @cache.length + count > MOST_CACHED
    at = @cache.length
    i = 0
    while i < count
      @cache << self[index + i]
      i += 1
    end
    @cached[key] = at
  end

  # The cached entries are copied from the table again on their next read. Emptied in place: the
  # game's table is frozen, so what it holds can change but not which objects.
  def forget_cached_entries
    @cached.clear
    @cache.clear
  end

  # A cache of no entries, for a table just made: #forget_cached_entries empties it.
  def start_cache
    @cached = {}
    @cache = []
    self
  end

  # The bytes of +count+ entries from +index+ on, and putting such bytes in from +index+ on.
  def entry_bytes(index, count) = byteslice(index << 1, count << 1)

  # Only the cached runs it overlaps are made again: a background's tiles follow a list a tile at
  # a time, and the rest of the screen's tiles stay as they were.
  def put_entry_bytes(index, bytes)
    bytesplice(index << 1, bytes.bytesize, bytes)
    past = index + (bytes.bytesize >> 1)
    @cached.delete_if { |key, _| (key >> 16) < past && (key >> 16) + (key & 0xFFFF) > index }
  end

  # A table of +total+ entries, the first +held+ of them this one's and the rest +fill+.
  def grown(held, total, fill) = self.class.of(byteslice(0, held << 1) + ([fill].pack("v") * (total - held)))
end

# Sixteen bits an entry, signed (an image's pixel, RG_NOT_DRAWN being -1; a map's cell).
class RgSignedHalves < RgHalves
  def [](index)
    at = index << 1
    half = getbyte(at) | (getbyte(at + 1) << 8)
    half >= 0x8000 ? half - 0x10000 : half
  end
end

# Thirty-two bits an entry, signed (a song's notes). Never written: a table of words the start file
# fills is written by the game unfrozen, an Array.
class RgWords < String
  # The table holding +bytes+, a binary String, four bytes an entry.
  def self.of(bytes) = allocate.replace(bytes)

  def [](index)
    at = index << 2
    word = getbyte(at) | (getbyte(at + 1) << 8) | (getbyte(at + 2) << 16) | (getbyte(at + 3) << 24)
    word >= 0x8000_0000 ? word - 0x1_0000_0000 : word
  end
end

def rg_start_file_fill_table(table, kept, count, at, high_byte_first)
  bytes = @rg_start_file.byteslice(at, count * RG_START_FILE_ENTRY_BYTES[kept])
  return table.replace(bytes) if table.is_a?(RgBytes)

  table.replace(bytes.unpack(RG_START_FILE_READS[high_byte_first][kept]))
end

# +count+ bytes of +samples+ from index +at+, each the file's byte from +file_at+ on, as a signed number.
def rg_start_file_fill_bytes(samples, at, count, file_at)
  samples[at, count] = @rg_start_file.byteslice(file_at, count).unpack("c*")
end

RG_FILL_TILE = 0
RG_TURN_MIRRORED = 1
RG_TURN_UPSIDE_DOWN = 2

# The place of the pixel at +row+ and +column+ of a picture read from the file: +across+ tiles wide,
# from +places_at+ on, each tile kept in the layout set by the numbers of +rules+ from +tile+ on (rg_runtime.c's
# start_file_place).
def rg_start_file_place(places_at, rules, tile, across, row, column)
  tile_bytes = rules[tile + RG_TILE_BYTES_AT]
  row_bits = rules[tile + RG_TILE_ROW_BITS_AT]
  start = places_at + ((((row / 8) * across) + (column / 8)) * tile_bytes)
  place = 0
  rules[tile + RG_TILE_PLANES_AT].times do |plane|
    bit = rules[tile + RG_TILE_PLANE_BITS_AT + plane] + ((row % 8) * row_bits) + rules[tile + RG_TILE_COLUMN_BITS_AT + (column % 8)]
    place |= ((@rg_start_file.getbyte(start + (bit / 8)) >> (bit % 8)) & 1) << plane
  end
  place
end

# rg_runtime.c's start_file_channel.
def rg_start_file_channel(kept, at, bits)
  level = (kept >> at) & ((1 << bits) - 1)
  bits >= 5 ? level : (level << (5 - bits)) | (level >> ((2 * bits) - 5))
end

# Colour +place+ of the colours from +colors_at+ on, kept in the layout set by the numbers of +rules+ from +format+ on
# (rg_runtime.c's start_file_color).
def rg_start_file_color(colors_at, rules, format, place)
  kept = @rg_start_file.byteslice(colors_at + (place * 2), 2).unpack1(rules[format + RG_COLOR_HIGH_BYTE_FIRST_AT] == 1 ? "n" : "v")
  bits = rules[format + RG_COLOR_CHANNEL_BITS_AT]
  rg_start_file_channel(kept, rules[format + RG_COLOR_RED_AT], bits) |
    (rg_start_file_channel(kept, rules[format + RG_COLOR_GREEN_AT], bits) << 5) |
    (rg_start_file_channel(kept, rules[format + RG_COLOR_BLUE_AT], bits) << 10)
end

# Colours that are no part of a picture, into the game's own array of them (rg_runtime.h,
# rg_start_file_fill_colors).
def rg_start_file_fill_colors(colors, first, count, at, format)
  count.times { |place| colors[first + place] = rg_start_file_color(at, format, 0, place) }
end

# The levels of a shading read from the file (rg_runtime.h, rg_start_file_fill_places).
def rg_start_file_fill_places(numbers, first, count, at, places)
  @rg_start_file.byteslice(at, count).bytes.each_with_index do |place, i|
    numbers[first + i] = place < places ? place : 0
  end
end

# rg_runtime.c's start_file_walked_color.
def rg_start_file_walked_color(color, far, steps)
  walked = 0
  [0, 5, 10].each do |shift|
    own = (color >> shift) & 31
    limit = (far >> shift) & 31
    moved = own < limit ? [own + steps, limit].min : [own - steps, limit].max
    walked |= moved << shift
  end
  walked
end

# Colours made from entries before them (rg_runtime.h, rg_start_file_walk_colors).
def rg_start_file_walk_colors(colors, first, count, made)
  count.times do |entry|
    colors[first + entry] = rg_start_file_walked_color(colors[made[entry * 3]], made[(entry * 3) + 1], made[(entry * 3) + 2])
  end
end

# rg_runtime.c's start_file_counted_walk_color.
def rg_start_file_counted_walk_color(color, far, step, count, steps, hold)
  walked = 0
  [0, 5, 10].each do |shift|
    height = (color >> shift) & 31
    level = (far >> shift) & 31
    toward = height > level ? 1 : -1
    (1..steps).each do |number|
      now = [count - (step * number), 0].max
      to_go = (height - level) * toward
      if to_go.negative?
        level -= toward * step
        level = height if ((height - level) * toward).positive?
      elsif to_go.positive? && to_go >= now
        level = (level + (toward * step)).clamp(0, 31)
        level = height if hold == 1 && ((height - level) * toward).negative?
      end
    end
    walked |= level << shift
  end
  walked
end

# Colours made by a walk that waits for a falling count (rg_runtime.h, rg_start_file_count_walk_colors).
def rg_start_file_count_walk_colors(colors, first, count, made)
  count.times do |entry|
    at = entry * 6
    colors[first + entry] = rg_start_file_counted_walk_color(colors[made[at]], made[at + 1], made[at + 2], made[at + 3], made[at + 4], made[at + 5])
  end
end

# rg_runtime.c's start_file_marked, of the sixteen bits +held+.
def rg_start_file_marked(held) = held > RG_MARKED_COLOR && held != 0xFFFF

# +color+, or the entry of +colors+ it names where it is a marker (rg_runtime.h).
def rg_start_file_marked_color(colors, color)
  held = color & 0xFFFF
  rg_start_file_marked(held) ? colors[held - RG_MARKED_COLOR - 1] : color
end

# The pixels written as markers, put in their colours (rg_runtime.h,
# rg_start_file_fill_marked_pixels). A marker kept in sixteen signed bits is below zero, so its
# sixteen bits are read. The game's pixels are frozen, so an unfrozen copy takes their place, as a
# picture's fill does.
def rg_start_file_fill_marked_pixels(colors, kind, _total, start, count)
  if kind == RG_FILL_TILE
    @rg_game_tile_pixels = @rg_game_tile_pixels.dup if @rg_game_tile_pixels.frozen?
    pixels = @rg_game_tile_pixels
  else
    @rg_game_image_pixels = @rg_game_image_pixels.dup if @rg_game_image_pixels.frozen?
    pixels = @rg_game_image_pixels
  end
  (start...(start + count)).each do |at|
    held = pixels[at] & 0xFFFF
    pixels[at] = colors[held - RG_MARKED_COLOR - 1] if rg_start_file_marked(held)
  end
end

# The numbers of a table of colours written as markers, put in their colours (rg_runtime.h,
# rg_start_file_fill_marked_numbers). The game writes such a table unfrozen.
def rg_start_file_fill_marked_numbers(colors, table, _kept, start, count)
  (start...(start + count)).each do |at|
    held = table[at]
    table[at] = colors[held - RG_MARKED_COLOR - 1] if held.positive? && held <= 0xFFFF && rg_start_file_marked(held)
  end
end

# One picture's pixels (rg_runtime.h, rg_start_file_fill_picture). The game's pixels are frozen, so
# the first picture filled puts an unfrozen copy in their place; the picture reads them from there
# on. The +total+ in the rules is how many there are, which the C needs.
def rg_start_file_fill_picture(rules)
  kind, _total, start, width, height, turn, across, places_at, colors_at, colors_count, swapped_count, places_by_byte, see_through, row_bytes = rules
  tile_format = RG_FILL_RULES_HEADER_NUMBERS
  color_format = tile_format + RG_TILE_FORMAT_NUMBERS
  held_places = color_format + RG_COLOR_FORMAT_NUMBERS
  held_colors = held_places + (places_at.negative? ? width * height : 0)
  swapped = held_colors + (colors_at.negative? ? colors_count : 0)
  if kind == RG_FILL_TILE
    @rg_game_tile_pixels = @rg_game_tile_pixels.dup if @rg_game_tile_pixels.frozen?
    pixels = @rg_game_tile_pixels
  else
    @rg_game_image_pixels = @rg_game_image_pixels.dup if @rg_game_image_pixels.frozen?
    pixels = @rg_game_image_pixels
  end
  height.times do |row|
    width.times do |column|
      from_row = (turn & RG_TURN_UPSIDE_DOWN).zero? ? row : height - 1 - row
      from_column = (turn & RG_TURN_MIRRORED).zero? ? column : width - 1 - column
      place = if places_at.negative?
                rules[held_places + (from_row * width) + from_column]
              elsif places_by_byte == 1
                @rg_start_file.getbyte(places_at + (from_row * row_bytes) + from_column)
              else
                rg_start_file_place(places_at, rules, tile_format, across, from_row, from_column)
              end
      color = if place == see_through
                kind == RG_FILL_TILE ? RG_SEE_THROUGH : -1
              elsif place < swapped_count
                rules[swapped + place]
              elsif place >= colors_count
                0
              elsif colors_at.negative?
                rules[held_colors + place]
              else
                rg_start_file_color(colors_at, rules, color_format, place)
              end
      pixels[start + (row * width) + column] = color
    end
  end
end

# The number the two bytes from +at+ in the file hold, low byte first, 0 or more.
def rg_start_file_half(at) = @rg_start_file.getbyte(at) | (@rg_start_file.getbyte(at + 1) << 8)

# A frame of a sprite in the file is a record of VBlank's own, one layout whatever the original:
# lib/vblank/original/frame_record.rb (Original::FrameRecord) is where it is written down, and its
# numbers (RG_FRAME_, RG_PIECE_) are written ahead of this file from there. Every number is low
# byte first: a frame is the pieces it holds and the pieces the original names, two bytes each,
# then RG_FRAME_PIECE_BYTES a piece.
#
# One piece of a pose's frame, its record from +at+ in the file, painted into +places+, behind what
# is there already, each place it draws moved on by +shift+ (rg_runtime.c's start_file_paint_piece).
# +tile_format+ is where that layout starts in +rules+.
def rg_start_file_paint_piece(places, width, height, at, rules, tile_format, origin_x, origin_y, tiles_at, tile_count, shift)
  left = origin_x + ((rg_start_file_half(at + RG_PIECE_X_AT) ^ 0x8000) - 0x8000)
  top = origin_y + ((rg_start_file_half(at + RG_PIECE_Y_AT) ^ 0x8000) - 0x8000)
  first_tile = rg_start_file_half(at + RG_PIECE_TILE_AT)
  column_step = rg_start_file_half(at + RG_PIECE_COLUMN_STEP_AT)
  row_step = rg_start_file_half(at + RG_PIECE_ROW_STEP_AT)
  columns = @rg_start_file.getbyte(at + RG_PIECE_COLUMNS_AT)
  rows = @rg_start_file.getbyte(at + RG_PIECE_ROWS_AT)
  turns = @rg_start_file.getbyte(at + RG_PIECE_TURNS_AT)
  mirrored = turns.anybits?(RG_PIECE_MIRRORED)
  upside_down = turns.anybits?(RG_PIECE_UPSIDE_DOWN)
  across = columns * 8
  tall = rows * 8
  tile_bytes = rules[tile_format + RG_TILE_BYTES_AT]
  tall.times do |y|
    down = top + y
    next if down.negative? || down >= height

    across.times do |x|
      along = left + x
      next if along.negative? || along >= width || places[(down * width) + along] != 0

      from_x = mirrored ? across - 1 - x : x
      from_y = upside_down ? tall - 1 - y : y
      column = from_x / 8
      row = from_y / 8
      tile = first_tile + (column * column_step) + (row * row_step)
      next if tile >= tile_count

      place = rg_start_file_place(tiles_at + (tile * tile_bytes), rules, tile_format, 1, from_y % 8, from_x % 8)
      places[(down * width) + along] = place.zero? ? 0 : place + shift
    end
  end
end

# Whether the piece whose record is at +at+ is painted (rg_runtime.c's start_file_piece_painted).
def rg_start_file_piece_painted?(at, only_bank, banks_mask)
  bank = rg_start_file_half(at + RG_PIECE_BANK_AT)
  return false if !only_bank.negative? && bank != only_bank

  banks_mask.zero? || (bank < 31 && banks_mask.anybits?(1 << bank))
end

# How far into a pose of several banks' colours a piece counts its places (rg_runtime.c's
# start_file_piece_shift).
def rg_start_file_piece_shift(at, banks_mask, bank_places)
  return 0 if banks_mask.zero?

  bank = rg_start_file_half(at + RG_PIECE_BANK_AT)
  (0...[bank, 31].min).count { |named| banks_mask.anybits?(1 << named) } * bank_places
end

# How many pieces the frame whose entry is at +entry_at+ holds, and where the first of them is in
# the file: [count, first] (rg_runtime.c's start_file_frame_pieces). The frame's entry says where
# its record starts, counted from +records_at+; 0 is a frame with no record. The file is the
# player's: a record is read while it is inside the file.
def rg_start_file_frame_pieces(entry_at, records_at)
  size = @rg_start_file.bytesize
  offset = entry_at + RG_FRAME_ENTRY_BYTES <= size ? rg_start_file_half(entry_at) | (rg_start_file_half(entry_at + 2) << 16) : 0
  return [0, 0] unless offset != 0 && records_at + offset + RG_FRAME_HEADER_BYTES <= size

  first = records_at + offset + RG_FRAME_HEADER_BYTES
  [[rg_start_file_half(first - RG_FRAME_HEADER_BYTES), (size - first) / RG_FRAME_PIECE_BYTES].min, first]
end

# Colours of a list the file chooses (rg_runtime.h, rg_start_file_choose_colors).
def rg_start_file_choose_colors(colors, first, count, rules)
  entry_at, records_at, colors_at, list_colors, lists, first_place = rules
  pieces, first_piece = rg_start_file_frame_pieces(entry_at, records_at)
  list = pieces.positive? ? rg_start_file_half(first_piece + RG_PIECE_BANK_AT) : 0
  count.times do |entry|
    colors[first + entry] = if list < lists
                              rg_start_file_color(colors_at + (list * list_colors * 2), rules, RG_CHOSEN_COLORS_HEADER_NUMBERS, first_place + entry)
                            else
                              0
                            end
  end
end

# The bank a frame's front piece names (rg_runtime.h, rg_start_file_frame_bank).
def rg_start_file_frame_bank(entry_at, records_at)
  pieces, first_piece = rg_start_file_frame_pieces(entry_at, records_at)
  pieces.positive? ? rg_start_file_half(first_piece + RG_PIECE_BANK_AT) : 0
end

# rg_runtime.c's tile_pose_listed_pieces
def rg_tile_pose_listed_pieces(pieces, count, tall)
  list = [0]
  taken = Array.new(count, false)
  count.times do |p|
    next if taken[p]

    dx, dy, tile = pieces[3 * p, 3]
    if tall == 16
      later = ((p + 1)...count).reject { |o| taken[o] || pieces[3 * o] != dx }
      under = later.find { |o| pieces[(3 * o) + 1] == dy + 8 && pieces[(3 * o) + 2] == tile + 1 }
      over = later.find { |o| pieces[(3 * o) + 1] == dy - 8 && pieces[(3 * o) + 2] == tile - 1 } unless under
      if (under || over) && (under ? tile : tile - 1).even?
        taken[under || over] = true
        dy -= 8 if over
      end
    end
    list.push(dx, dy, 8, tall)
    list[0] += 1
  end
  list.freeze
end

# The pieces of a pose of sprite tiles whose pieces are a frame in the file (rg_runtime.h,
# rg_start_file_fill_tile_pose).
def rg_start_file_fill_tile_pose(pieces, rules)
  entry_at, records_at, origin_x, origin_y, first_tile, tile_count, width, height, room = rules
  count, first = rg_start_file_frame_pieces(entry_at, records_at)
  kept = 0
  count.times do |piece|
    at = first + (piece * RG_FRAME_PIECE_BYTES)
    left = origin_x + ((rg_start_file_half(at + RG_PIECE_X_AT) ^ 0x8000) - 0x8000)
    top = origin_y + ((rg_start_file_half(at + RG_PIECE_Y_AT) ^ 0x8000) - 0x8000)
    tile = rg_start_file_half(at + RG_PIECE_TILE_AT)
    column_step = rg_start_file_half(at + RG_PIECE_COLUMN_STEP_AT)
    row_step = rg_start_file_half(at + RG_PIECE_ROW_STEP_AT)
    turned = @rg_start_file.getbyte(at + RG_PIECE_TURNS_AT).anybits?(RG_PIECE_MIRRORED | RG_PIECE_UPSIDE_DOWN)
    @rg_start_file.getbyte(at + RG_PIECE_ROWS_AT).times do |row|
      @rg_start_file.getbyte(at + RG_PIECE_COLUMNS_AT).times do |column|
        dx = left + (column * 8)
        dy = top + (row * 8)
        shown = tile + (column * column_step) + (row * row_step) - first_tile
        next if turned || dx.negative? || dy.negative? || dx % 8 != 0 || dy % 8 != 0 || dx + 8 > width || dy + 8 > height ||
                shown.negative? || shown >= tile_count || kept >= room
        next if (0...kept).any? { |before| pieces[3 * before] == dx && pieces[(3 * before) + 1] == dy }

        pieces[3 * kept] = dx
        pieces[(3 * kept) + 1] = dy
        pieces[(3 * kept) + 2] = shown
        kept += 1
      end
    end
  end
  tall, images = rules[9], rules[10]
  if tall.positive? && images.positive?
    listed = rg_tile_pose_listed_pieces(pieces, kept, tall)
    images.times { |image| rg_screen_read_image_pieces(rules[11 + image], listed) }
  end
  (kept...room).each { |left| pieces[3 * left, 3] = [0, 0, -1] }
end

# A pose's pieces as the console's sprite table holds them (rg_runtime.c's start_file_pose_pieces
# and pose_listed_pieces, which say how).
RG_PIECES_SQUARES = 2
RG_PIECES_RECTANGLES = 3
RG_MOST_RECTANGLE_TILES = 4

# One block of a frame's piece: where it is in the picture, how big, which piece it is from, and
# which of its 8x8 squares draw nothing, left top, right top, left bottom, right bottom.
RgPoseBlock = Struct.new(:left, :top, :side, :group, :blank)

# rg_runtime.c's start_file_tile_blank
def rg_start_file_tile_blank?(tile, rules, tile_format, tiles_at, tile_count)
  return true if tile >= tile_count

  at = tiles_at + (tile * rules[tile_format + RG_TILE_BYTES_AT])
  (0...8).all? { |row| (0...8).all? { |column| rg_start_file_place(at, rules, tile_format, 1, row, column).zero? } }
end

# rg_runtime.c's pose_listed_pieces
def rg_pose_listed_pieces(blocks, columns, rows, shape, tall)
  list = [0]
  entry = lambda do |left, top, width, height|
    list.push(left, top, width, height)
    list[0] += 1
  end
  all_blank = ->(block) { block.blank.first(block.side == 16 ? 4 : 1).all? }
  if [RG_PIECES_SQUARES, RG_PIECES_RECTANGLES].include?(shape)
    blocks.each_with_index do |block, b|
      group = block.group
      whole = shape == RG_PIECES_RECTANGLES && columns[group] <= RG_MOST_RECTANGLE_TILES && rows[group] <= RG_MOST_RECTANGLE_TILES
      unless whole
        entry.call(block.left, block.top, block.side, block.side) unless all_blank.call(block)
        next
      end
      next if b.positive? && blocks[b - 1].group == group

      inside = blocks.select { |other| other.group == group }
      next if inside.all?(&all_blank)

      entry.call(inside.map(&:left).min, inside.map(&:top).min, columns[group] * 8, rows[group] * 8)
    end
    return list.freeze
  end
  squares = blocks.flat_map do |block|
    next [[block.left, block.top, block.blank[0]]] if block.side == 8

    (0...4).reject { |q| block.blank[q] }.map { |q| [block.left + ((q % 2) * 8), block.top + ((q / 2) * 8), false] }
  end
  taken = Array.new(squares.length, false)
  squares.each_with_index do |(left, top, blank), s|
    next if taken[s]

    if tall == 16
      later = ((s + 1)...squares.length).select { |o| !taken[o] && squares[o][0] == left }
      under = later.find { |o| squares[o][1] == top + 8 }
      over = later.find { |o| squares[o][1] == top - 8 } unless under
      partner = under || over
      if partner
        blank &&= squares[partner][2]
        taken[partner] = true
        top -= 8 if over
      end
    end
    entry.call(left, top, 8, tall) unless blank
  end
  list.freeze
end

# rg_runtime.c's start_file_pose_pieces
def rg_start_file_pose_pieces(first, count, only_bank, banks_mask, rules, tile_format, origin_x, origin_y, tiles_at, tile_count,
                              width, height, turn, shape, tall)
  blocks = []
  columns = Array.new(count, 0)
  rows = Array.new(count, 0)
  count.times do |piece|
    at = first + (piece * RG_FRAME_PIECE_BYTES)
    next unless rg_start_file_piece_painted?(at, only_bank, banks_mask)

    x = origin_x + ((rg_start_file_half(at + RG_PIECE_X_AT) ^ 0x8000) - 0x8000)
    y = origin_y + ((rg_start_file_half(at + RG_PIECE_Y_AT) ^ 0x8000) - 0x8000)
    first_tile = rg_start_file_half(at + RG_PIECE_TILE_AT)
    column_step = rg_start_file_half(at + RG_PIECE_COLUMN_STEP_AT)
    row_step = rg_start_file_half(at + RG_PIECE_ROW_STEP_AT)
    wide = columns[piece] = @rg_start_file.getbyte(at + RG_PIECE_COLUMNS_AT)
    high = rows[piece] = @rg_start_file.getbyte(at + RG_PIECE_ROWS_AT)
    turns = @rg_start_file.getbyte(at + RG_PIECE_TURNS_AT)
    mirrored = turns.anybits?(RG_PIECE_MIRRORED)
    upside_down = turns.anybits?(RG_PIECE_UPSIDE_DOWN)
    (0...high).step(2) do |row|
      (0...wide).step(2) do |column|
        big = column + 2 <= wide && row + 2 <= high
        (row...[row + 2, high].min).each do |r|
          (column...[column + 2, wide].min).each do |c|
            tile = first_tile + ((mirrored ? wide - 1 - c : c) * column_step) + ((upside_down ? high - 1 - r : r) * row_step)
            blank = rg_start_file_tile_blank?(tile, rules, tile_format, tiles_at, tile_count)
            if big
              blocks << RgPoseBlock.new(x + (column * 8), y + (row * 8), 16, piece, Array.new(4, false)) if r == row && c == column
              blocks.last.blank[((r - row) * 2) + (c - column)] = blank
            else
              blocks << RgPoseBlock.new(x + (c * 8), y + (r * 8), 8, piece, [blank, false, false, false])
            end
          end
        end
      end
    end
  end
  blocks.each do |block|
    if turn.anybits?(RG_TURN_MIRRORED)
      block.left = width - block.left - block.side
      block.blank = block.blank.values_at(1, 0, 3, 2)
    end
    if turn.anybits?(RG_TURN_UPSIDE_DOWN)
      block.top = height - block.top - block.side
      block.blank = block.blank.values_at(2, 3, 0, 1)
    end
  end
  rg_pose_listed_pieces(blocks, columns, rows, shape, tall)
end

# The pixels of a pose whose pieces are in the file (rg_runtime.h, rg_start_file_fill_pose). The
# game's pixels are frozen, so an unfrozen copy takes their place, as a picture's fill does.
def rg_start_file_fill_pose(rules)
  kind, _total, copies, width, height, turn, colors_at, colors_count, entry_at, records_at, origin_x, origin_y,
    tiles_at, tile_count, only_bank, piece_shape, piece_tall, place_count, banks_mask, bank_places = rules
  tile_format = RG_FILL_POSE_HEADER_NUMBERS
  color_format = tile_format + RG_TILE_FORMAT_NUMBERS
  held_colors = color_format + RG_COLOR_FORMAT_NUMBERS
  copy = held_colors + (colors_at.negative? ? colors_count : 0)
  count, first = rg_start_file_frame_pieces(entry_at, records_at)
  places = Array.new(width * height, 0)
  count.times do |piece|
    at = first + (piece * RG_FRAME_PIECE_BYTES)
    next unless rg_start_file_piece_painted?(at, only_bank, banks_mask)

    rg_start_file_paint_piece(places, width, height, at, rules, tile_format, origin_x, origin_y, tiles_at, tile_count,
                              rg_start_file_piece_shift(at, banks_mask, bank_places))
  end
  unless kind == RG_FILL_TILE || piece_shape.zero?
    pieces = rg_start_file_pose_pieces(first, count, only_bank, banks_mask, rules, tile_format, origin_x, origin_y, tiles_at, tile_count,
                                       width, height, turn, piece_shape, piece_tall)
  end
  if kind == RG_FILL_TILE
    @rg_game_tile_pixels = @rg_game_tile_pixels.dup if @rg_game_tile_pixels.frozen?
    pixels = @rg_game_tile_pixels
  else
    @rg_game_image_pixels = @rg_game_image_pixels.dup if @rg_game_image_pixels.frozen?
    pixels = @rg_game_image_pixels
  end
  # rg_runtime.c's pose_place_color
  place_color = lambda do |place, swapped, swapped_count|
    if place.zero?
      kind == RG_FILL_TILE ? RG_SEE_THROUGH : -1
    elsif place < swapped_count
      rules[swapped + place]
    elsif place >= colors_count
      0
    elsif colors_at.negative?
      rules[held_colors + place]
    else
      rg_start_file_color(colors_at, rules, color_format, place)
    end
  end
  # The frame painted once, written into each copy of the picture in that copy's colours, or, for
  # a copy held once, as its places, and the colour of each place after.
  places_written_at = -1
  copies.times do
    start = rules[copy]
    place_colors_at = rules[copy + 1]
    image = rules[copy + 2]
    swapped_count = rules[copy + 3]
    swapped = copy + 4
    rg_screen_read_image_pieces(image, pieces) if pieces && !image.negative?
    copy = swapped + swapped_count
    if place_colors_at.negative?
      height.times do |row|
        width.times do |column|
          from_row = (turn & RG_TURN_UPSIDE_DOWN).zero? ? row : height - 1 - row
          from_column = (turn & RG_TURN_MIRRORED).zero? ? column : width - 1 - column
          pixels[start + (row * width) + column] = place_color.call(places[(from_row * width) + from_column], swapped, swapped_count)
        end
      end
      next
    end
    unless start == places_written_at
      height.times do |row|
        width.times do |column|
          from_row = (turn & RG_TURN_UPSIDE_DOWN).zero? ? row : height - 1 - row
          from_column = (turn & RG_TURN_MIRRORED).zero? ? column : width - 1 - column
          place = places[(from_row * width) + from_column]
          pixels[start + (row * width) + column] = place.zero? ? -1 : place
        end
      end
      places_written_at = start
    end
    place_count.times { |place| pixels[place_colors_at + place] = place_color.call(place, swapped, swapped_count) }
  end
end

# A tile the game holds that draws something the file does not fill, put into the room made for its
# background (rg_runtime.h, rg_start_file_put_tile_pixels).
def rg_start_file_put_tile_pixels(_total, start, count, pixels)
  @rg_game_tile_pixels = @rg_game_tile_pixels.dup if @rg_game_tile_pixels.frozen?
  table = @rg_game_tile_pixels
  count.times { |i| table[start + i] = pixels[i] }
end

# The pixels made +total+ long where the game holds the first +held+: room for what the file fills
# whole, which the game is written without (rg_screen.h, rg_screen_tile_pixels_room and
# rg_screen_image_pixels_room). Unfrozen, as a fill's copy is.
def rg_screen_tile_pixels_room(total, held)
  @rg_game_tile_pixels = @rg_game_tile_pixels.grown(held, total, RG_SEE_THROUGH)
end

def rg_screen_image_pixels_room(total, held)
  @rg_game_image_pixels = @rg_game_image_pixels.grown(held, total, RG_NOT_DRAWN)
end

# How String#unpack reads the cells of a map in the file: a byte each (a map of tile numbers), two
# bytes (a console's own cell), or four (VBlank's own record, Original::MapCell, low byte first).
def rg_start_file_cell_unpacking(cell_bytes, map_high_byte_first)
  case cell_bytes
  when 1 then "C*"
  when 4 then map_high_byte_first == 1 ? "N*" : "V*"
  else map_high_byte_first == 1 ? "n*" : "v*"
  end
end

# Where the tile +down+ and +along+ of map cell +cell+ is among the places of such a map
# (rg_runtime.c's start_file_map_place).
def rg_start_file_map_place(cell, down, along, across, side)
  ((((cell / across) * side) + down) * across * side) + ((cell % across) * side) + along
end

# The tiles as drawn of the background the runtime knows by +background+ (rg_runtime.h,
# rg_drawn_tiles): an Array of records, or nil for a background with none.
def rg_drawn_tiles(background) = @rg_drawn_tiles&.[](background)

# The told cells' tiles drawn from one list a background whose map is in the file follows
# (rg_runtime.h, rg_start_file_fill_followed_tiles). The game writes +followed+ unfrozen.
def rg_start_file_fill_followed_tiles(followed, rules, banks)
  map_high_byte_first = rules[6]
  bank_at, bank_bits = rules[10, 2]
  bank_count = rules[16]
  cell_bytes = rules[20]
  kept_as = rg_start_file_cell_unpacking(cell_bytes, map_high_byte_first)
  count = followed[2]
  told_at, told_count, told_first = rules[21, 3]
  @rg_start_file.byteslice(told_at, told_count * cell_bytes).unpack(kept_as).each_with_index do |word, told|
    bank = (word >> bank_at) & ((1 << bank_bits) - 1)
    next if bank >= bank_count || bank > 30 || banks[bank].zero?

    followed[3 + count] = told_first + told
    count += 1
  end
  followed[2] = count
end

# The told cells of such a background naming a tile that takes turns through pictures
# (rg_runtime.h, rg_start_file_fill_moving_cells).
def rg_start_file_fill_moving_cells(painted, rules, moving, pointed)
  map_high_byte_first = rules[6]
  cell_bytes, told_at, told_count, told_first = rules[20, 4]
  kept_as = rg_start_file_cell_unpacking(cell_bytes, map_high_byte_first)
  @rg_start_file.byteslice(told_at, told_count * cell_bytes).unpack(kept_as).each_with_index do |word, told|
    rg_start_file_mark_moving_tile(painted, rules, moving, pointed, word, 0, 0, told_first + told)
  end
end

# Which told cells of such a background are in front of the sprites (rg_runtime.h,
# rg_start_file_fill_front_tiles). The game writes +front+ unfrozen.
def rg_start_file_fill_front_tiles(front, rules, start, front_bit)
  map_high_byte_first = rules[6]
  cell_bytes, told_at, told_count, told_first = rules[20, 4]
  kept_as = rg_start_file_cell_unpacking(cell_bytes, map_high_byte_first)
  @rg_start_file.byteslice(told_at, told_count * cell_bytes).unpack(kept_as).each_with_index do |word, told|
    front[start + told_first + told] = word[front_bit]
  end
end

# One tile of a cell of such a background, shown as a run's tile where it takes turns, and that
# run marked in +pointed+ (rg_runtime.c's start_file_mark_moving_tile).
def rg_start_file_mark_moving_tile(painted, rules, moving, pointed, word, down, along, slot)
  side = rules[5]
  tile_bits, mirror_bit, flip_bit, bank_at, bank_bits, row_tiles = rules[7, 6]
  bank_count = rules[16]
  start, count = moving[0, 2]
  entry = 1 + (bank_count * 8)
  first_tile = word & ((1 << tile_bits) - 1)
  mirrored = word[mirror_bit]
  upside_down = word[flip_bit]
  bank = (word >> bank_at) & ((1 << bank_bits) - 1)
  return if bank >= bank_count

  tile = first_tile + ((upside_down == 1 ? side - 1 - down : down) * row_tiles) + (mirrored == 1 ? side - 1 - along : along)
  which = (0...count).find { |each| moving[2 + (each * entry)] == tile } or return
  shown = 2 + (which * entry) + 1 + (((bank * 4) + mirrored + (2 * upside_down)) * 2)
  painted[start + (2 * slot)] = moving[shown]
  painted[start + (2 * slot) + 1] = moving[shown + 1]
  pointed[moving[shown]] = 1
end

# Tiles of the file as a run of painted tiles keeps them (rg_runtime.h, rg_start_file_fill_painted_tiles).
def rg_start_file_fill_painted_tiles(table, tiles, rules)
  bytes = Array.new(tiles) do |tile|
    at = rules[RG_TILE_FORMAT_NUMBERS + (2 * tile)]
    turn = rules[RG_TILE_FORMAT_NUMBERS + (2 * tile) + 1]
    Array.new(32) do |byte|
      row = byte / 4
      column = (byte % 4) * 2
      from_row = turn.anybits?(RG_TURN_UPSIDE_DOWN) ? 7 - row : row
      near, far = turn.anybits?(RG_TURN_MIRRORED) ? [7 - column, 6 - column] : [column, column + 1]
      (rg_start_file_place(at, rules, 0, 1, from_row, near) & 0xF) | ((rg_start_file_place(at, rules, 0, 1, from_row, far) & 0xF) << 4)
    end
  end.flatten
  table.is_a?(RgBytes) ? table.replace(bytes.pack("C*")) : table.replace(bytes)
end

# The tiles of a background whose map is in the file (rg_runtime.h, rg_start_file_fill_background).
# The game's tile pixels are frozen, so an unfrozen copy takes their place, as a picture's fill does.
#
# Each different tile as drawn is given its cell once in its pool (rg_runtime.c's pool_tiles), by the
# number rg_start_file_tile_key gives it, from the pool's first map to its last.
def rg_start_file_fill_background(rules, map_cells, moving, pointed)
  map_at, cells, across, side, map_high_byte_first = rules[2, 5]
  cell_bytes, told_at, told_count, told_first = rules[20, 4]
  cells_at, _places, pool_flags, ends_pool = rules[25, 4]
  @rg_game_tile_pixels = @rg_game_tile_pixels.dup if @rg_game_tile_pixels.frozen?
  if pool_flags & RG_FILL_STARTS_POOL != 0
    @rg_start_file_pool_tiles = {}
    rg_start_file_fill_pool_art(rules)
  end
  pool = @rg_start_file_pool_tiles
  kept_as = rg_start_file_cell_unpacking(cell_bytes, map_high_byte_first)
  @rg_start_file.byteslice(map_at, cells * cell_bytes).unpack(kept_as).each_with_index do |word, cell|
    side.times do |down|
      side.times do |along|
        key = rg_start_file_tile_key(rules, word, down, along)
        shown = pool[key] ||= rg_start_file_drawn_cell(rules, moving, pointed, word, down, along)
        map_cells[cells_at + rg_start_file_map_place(cell, down, along, across, side)] = shown
      end
    end
  end
  @rg_start_file_pool_tiles = nil if ends_pool == 1
  return if told_count.zero?

  @rg_start_file.byteslice(told_at, told_count * cell_bytes).unpack(kept_as).each_with_index do |word, told|
    rg_start_file_paint_cell_tile(rules, word, 0, 0, told_first + told)
  end
end

# The number a tile as drawn is known by in its pool (rg_runtime.c's start_file_tile_key): a tile
# past the file's is one number whatever else, and a bank past the colours one more bank.
def rg_start_file_tile_key(rules, word, down, along)
  side = rules[5]
  tile_bits, mirror_bit, flip_bit, bank_at, bank_bits, row_tiles = rules[7, 6]
  tile_count = rules[14]
  bank_count = rules[16]
  mirrored = word[mirror_bit]
  upside_down = word[flip_bit]
  banks = bank_count + 1
  tile = (word & ((1 << tile_bits) - 1)) + ((upside_down == 1 ? side - 1 - down : down) * row_tiles) +
         (mirrored == 1 ? side - 1 - along : along)
  return tile_count * banks * 8 if tile >= tile_count

  bank = [(word >> bank_at) & ((1 << bank_bits) - 1), bank_count].min
  (((((tile * banks) + bank) * 2) + mirrored) * 4) + (upside_down * 2) + word[rules[29]]
end

# A tile as drawn of a background read from the file (rg_runtime.h, RG_DRAWN_*).
RG_DRAWN_PLACES_MASK = 0xFFFF
RG_DRAWN_TABLE_SHIFT = 16
RG_DRAWN_TABLE_MASK = 0xFFF
RG_DRAWN_MIRRORED = 1 << 28
RG_DRAWN_UPSIDE_DOWN = 1 << 29
RG_DRAWN_IN_FRONT = 1 << 30
RG_DRAWN_RUN = 1 << 31
RG_MOST_DRAWN_CELL = 32_767

# The slot's tiles as places, and the tables of colours of every bank in every set of colours, of
# the pool whose first map's rules are +rules+ (rg_runtime.c's start_file_fill_pool_art).
def rg_start_file_fill_pool_art(rules)
  start = rules[1]
  tiles_at, tile_count, colors_at, bank_count, bank_size, sets, held = rules[13, 7]
  set_tiles = rules[24]
  places = rules[26]
  tiles_per_bank = rules[31]
  solid = rules[27] & RG_FILL_FIRST_COLOR_SOLID != 0
  tile_format = RG_FILL_BACKGROUND_HEADER_NUMBERS
  color_format = tile_format + RG_TILE_FORMAT_NUMBERS
  lists = color_format + RG_COLOR_FORMAT_NUMBERS
  tile_bytes = rules[tile_format + RG_TILE_BYTES_AT]
  pixels = @rg_game_tile_pixels
  tile_count.times do |tile|
    64.times { |at| pixels[places + (tile * 64) + at] = rg_start_file_place(tiles_at + (tile * tile_bytes), rules, tile_format, 1, at / 8, at % 8) }
  end
  sets.times do |set|
    (bank_count + 1).times do |bank|
      list = lists + (((set * bank_count) + bank) * (1 + bank_size))
      table = start + (((set * set_tiles) + held + (bank * tiles_per_bank)) * 64)
      bank_size.times do |place|
        pixels[table + place] = if place.zero? && !solid
                                  RG_SEE_THROUGH
                                elsif bank >= bank_count
                                  0
                                elsif rules[list].negative?
                                  rules[list + 1 + place]
                                elsif rules[list] < bank_count
                                  rg_start_file_color(colors_at + (rules[list] * bank_size * 2), rules, color_format, place)
                                else
                                  0
                                end
      end
    end
  end
end

# The cell of the map that shows the tile +down+ and +along+ of the cell +word+ (rg_runtime.c's
# start_file_drawn_cell).
def rg_start_file_drawn_cell(rules, moving, pointed, word, down, along)
  side = rules[5]
  tile_bits, mirror_bit, flip_bit, bank_at, bank_bits, row_tiles = rules[7, 6]
  tile_count = rules[14]
  bank_count = rules[16]
  held = rules[19]
  set_tiles = rules[24]
  front_bit, background, tiles_per_bank, first_place, first_table = rules[29, 5]
  mirrored = word[mirror_bit]
  upside_down = word[flip_bit]
  bank = (word >> bank_at) & ((1 << bank_bits) - 1)
  tile = (word & ((1 << tile_bits) - 1)) + ((upside_down == 1 ? side - 1 - down : down) * row_tiles) +
         (mirrored == 1 ? side - 1 - along : along)
  return -1 if tile >= tile_count

  entry = 1 + (bank_count * 8)
  which = (0...moving[1]).find { |each| moving[2 + (each * entry)] == tile } if bank < bank_count
  record = if which
             shown = 2 + (which * entry) + 1 + (((bank * 4) + mirrored + (2 * upside_down)) * 2)
             pointed[moving[shown]] = 1
             RG_DRAWN_RUN | moving[shown] | (moving[shown + 1] << RG_DRAWN_TABLE_SHIFT)
           else
             table = held - first_table + ([bank, bank_count].min * tiles_per_bank)
             (first_place + tile) | (table << RG_DRAWN_TABLE_SHIFT) | (mirrored * RG_DRAWN_MIRRORED) | (upside_down * RG_DRAWN_UPSIDE_DOWN)
           end
  record |= RG_DRAWN_IN_FRONT if word[front_bit] == 1
  drawn = ((@rg_drawn_tiles ||= [])[background] ||= [])
  number = set_tiles + drawn.length
  drawn << record
  if number > RG_MOST_DRAWN_CELL
    rg_fault("a background read from the data pack names more different tiles than this build can draw " \
             "(#{RG_MOST_DRAWN_CELL - set_tiles} at most). To fix this, build the game all-in-one")
  end
  number
end

# One tile of a cell of such a background, painted into tile +slot+ of each set of its tiles
# (rg_runtime.c's start_file_paint_cell_tile).
def rg_start_file_paint_cell_tile(rules, word, down, along, slot)
  _total, start, _map_at, _cells, _across, side, _high_byte_first, tile_bits, mirror_bit, flip_bit, bank_at, bank_bits, row_tiles,
    tiles_at, tile_count, colors_at, bank_count, bank_size, sets = rules
  set_tiles = rules[24]
  solid = rules[27] & RG_FILL_FIRST_COLOR_SOLID != 0
  tile_format = RG_FILL_BACKGROUND_HEADER_NUMBERS
  color_format = tile_format + RG_TILE_FORMAT_NUMBERS
  lists = color_format + RG_COLOR_FORMAT_NUMBERS
  tile_bytes = rules[tile_format + RG_TILE_BYTES_AT]
  pixels = @rg_game_tile_pixels
  first_tile = word & ((1 << tile_bits) - 1)
  mirrored = word[mirror_bit] == 1
  upside_down = word[flip_bit] == 1
  bank = (word >> bank_at) & ((1 << bank_bits) - 1)
  tile = first_tile + ((upside_down ? side - 1 - down : down) * row_tiles) + (mirrored ? side - 1 - along : along)
  places = Array.new(64) do |at|
    next 0 unless tile < tile_count

    row = at / 8
    column = at % 8
    rg_start_file_place(tiles_at + (tile * tile_bytes), rules, tile_format, 1,
                        upside_down ? 7 - row : row, mirrored ? 7 - column : column)
  end
  sets.times do |set|
    list = lists + (((set * bank_count) + bank) * (1 + bank_size))
    drawn = start + (((set * set_tiles) + slot) * 64)
    places.each_with_index do |place, at|
      pixels[drawn + at] = if place.zero? && !solid
                             RG_SEE_THROUGH
                           elsif bank >= bank_count
                             0
                           elsif rules[list].negative?
                             rules[list + 1 + place]
                           elsif rules[list] < bank_count
                             rg_start_file_color(colors_at + (rules[list] * bank_size * 2), rules, color_format, place)
                           else
                             0
                           end
    end
  end
end

# --- timers (Reference @timers) ---

# One timer: whether it has ever been started, whether it is running, its rate, and how far it has
# ticked since it was last started, in +frames_a_second+-ths of a tick — each frame adds its rate,
# and the whole ticks are how many whole +frames_a_second+ that comes to. Whole numbers, as the
# interpreter keeps them (Reference#accrue_timer), so the two cross a whole tick on the same frame.
class RgTimer
  attr_accessor :started, :running, :ticks_a_second, :frames_a_second, :parts

  def initialize
    @started = false
    @running = false
    @ticks_a_second = 0
    @frames_a_second = 0 # Nought until started, as in the C and JavaScript runtimes
    @parts = 0
  end

  # How many whole times it has ticked since it was started (Reference#whole_overflows).
  def whole_ticks = @parts / @frames_a_second
end

def rg_fault_unless_timer(timer)
  return if timer >= 0 && timer < RG_MAX_TIMERS

  rg_fault("timer number #{timer} is not one of the #{RG_MAX_TIMERS} there is room for")
end

# Reference#exec_timer_start: started again from nought.
def rg_timer_start(number, ticks_a_second, frames_a_second)
  rg_fault_unless_timer(number)
  timer = @rg_timers[number]
  @rg_timers_started << number unless timer.started
  timer.started = true
  timer.running = true
  timer.ticks_a_second = ticks_a_second
  timer.frames_a_second = frames_a_second
  timer.parts = 0
end

# Reference#exec_timer_stop: a timer never started has nothing to stop.
def rg_timer_stop(number)
  rg_fault_unless_timer(number)
  @rg_timers[number].running = false
end

# Reference#timer_ticks
def rg_timer_ticks(number)
  rg_fault_unless_timer(number)
  timer = @rg_timers[number]
  timer.started ? timer.whole_ticks % 65536 : 0
end

def rg_timer_ticking(timer) = timer == @rg_ticking ? 1 : 0

# A frame's worth of ticks more for +timer+ (Reference#accrue_timer), and how many whole ticks that
# crossed. How many is settled before the first handler runs, so a handler that stops its own timer,
# or starts it again, still finishes the ticks this frame crossed.
def rg_timer_ticks_crossed(timer)
  before = timer.whole_ticks
  timer.parts += timer.ticks_a_second
  timer.whole_ticks - before
end

# A handler that waits: runtime/rg_runtime.c says how a boundary's walk through the timers stops
# where a handler waits and carries on later. The same numbers, and the same steps.
RG_HANDLER_NONE_STOPPED = 0
RG_HANDLER_STOPPED = 1
RG_HANDLER_WAIT_OVER = 2

def rg_timer_handler_waited(waited)
  @rg_handler_waited = waited
end

def rg_timer_handler_paused = @rg_handler_state == RG_HANDLER_NONE_STOPPED ? 0 : 1
def rg_frame_ends_late = @rg_frame_end_pending

# The boundary's walk through every running timer, from where it stopped: 1 when a handler stopped
# to wait (marked RG_HANDLER_STOPPED), 0 when it is over.
def rg_walk_timers
  @rg_handler_state = RG_HANDLER_NONE_STOPPED
  while @rg_walk_place < @rg_timers_started.length
    number = @rg_timers_started[@rg_walk_place]
    timer = @rg_timers[number]
    @rg_walk_ticks_left = rg_timer_ticks_crossed(timer) if @rg_walk_ticks_left.zero? && timer.running
    while @rg_walk_ticks_left.positive?
      @rg_ticking = number
      @rg_handler_waited = 0
      rg_game_timer_ticks
      @rg_ticking = -1
      if @rg_handler_waited == 1
        @rg_handler_state = RG_HANDLER_STOPPED
        return 1
      end

      @rg_walk_ticks_left -= 1
    end
    @rg_walk_place += 1
  end
  @rg_walk_place = 0
  0
end

# The same at a boundary inside a stopped handler's wait: each handler run to its end.
def rg_timers_frame_inside_wait
  @rg_timers_started.each do |number|
    timer = @rg_timers[number]
    next unless timer.running

    crossed = rg_timer_ticks_crossed(timer)
    @rg_ticking = number
    crossed.times { rg_game_timer_ticks }
    @rg_ticking = -1
  end
end

# The game's next pass: rg_game_main, or a stopped handler carried on once its wait's boundary is over.
def rg_game_pass
  return rg_game_main if @rg_handler_state == RG_HANDLER_NONE_STOPPED
  return 1 if @rg_handler_state == RG_HANDLER_STOPPED

  @rg_frame_end_pending = 1 if rg_walk_timers.zero?
  1
end

# --- the cartridge's clock (Reference#value_of_clock) ---

# The windowless driver starts the clock at a moment of the test's: +seconds+ from the start of
# 1970 as such a clock counts them, +ticks+ more in cycles of the console's own clock
# (RG_CONSOLE_TICKS_A_SECOND), and whether the clock was ever set. From then it moves on one of
# the console's frames at each frame boundary.
#
# A chip that keeps no date (RG_CLOCK_KEEPS_DATE false, the Color's; IR::Clock.undated) counts
# only the days and the time of day since it started, taken as that many days on from 1 January
# 2000: so it starts on that day, at the time of day it was started at.
def rg_clock_starts_at(seconds, ticks, set)
  @rg_clock_present = 1
  @rg_clock_set = set != 0 ? 1 : 0
  @rg_clock_counts_frames = 1
  @rg_clock_seconds = RG_CLOCK_KEEPS_DATE ? seconds : (RG_UNDATED_FIRST_DAY * RG_SECONDS_A_DAY) + (seconds % RG_SECONDS_A_DAY)
  @rg_clock_ticks = ticks
end

# The days from the start of 1970 to a date, and back. A calendar of plain arithmetic, so the
# computer's time zone never comes into it: every fourth year a leap year, but not every
# hundredth, but every four hundredth. The year is counted from March, so the leap day falls at
# the end of it, and the counting goes in whole 400-year cycles, which always hold the same
# number of days. Ruby's / rounds down, which is the rounding a moment before 1970 needs.
def rg_days_from_date(year, month, day)
  year -= 1 if month <= 2
  era = year / 400
  year_of_era = year - (era * 400)
  day_of_year = (((153 * (month > 2 ? month - 3 : month + 9)) + 2) / 5) + day - 1
  day_of_era = (year_of_era * 365) + (year_of_era / 4) - (year_of_era / 100) + day_of_year
  (era * 146097) + day_of_era - 719468
end

# [year, month, day]
def rg_date_from_days(days)
  days += 719468
  era = days / 146097
  day_of_era = days - (era * 146097)
  year_of_era = (day_of_era - (day_of_era / 1460) + (day_of_era / 36524) - (day_of_era / 146096)) / 365
  day_of_year = day_of_era - ((365 * year_of_era) + (year_of_era / 4) - (year_of_era / 100))
  from_march = ((5 * day_of_year) + 2) / 153
  day = day_of_year - (((153 * from_march) + 2) / 5) + 1
  month = from_march < 10 ? from_march + 3 : from_march - 9
  [year_of_era + (era * 400) + (month <= 2 ? 1 : 0), month, day]
end

# A window gives what the computer's own clock reads instead, before the game starts and as each
# frame boundary hands the game its next frame.
def rg_clock_reads(year, month, day, hour, minute, second)
  @rg_clock_present = 1
  @rg_clock_set = 1
  @rg_clock_counts_frames = 0
  @rg_clock_seconds = (rg_days_from_date(year, month, day) * RG_SECONDS_A_DAY) + (hour * 3600) + (minute * 60) + second
  @rg_clock_ticks = 0
end

# A frame of the console's later.
def rg_clock_frame
  return if @rg_clock_counts_frames == 0

  @rg_clock_ticks += RG_CONSOLE_TICKS_A_FRAME
  @rg_clock_seconds += @rg_clock_ticks / RG_CONSOLE_TICKS_A_SECOND
  @rg_clock_ticks %= RG_CONSOLE_TICKS_A_SECOND
end

# A chip that keeps no date has no date of its own to give, so it reads as never set until the
# game has set a time on it: an offset of anything but nought (IR::Clock.undated_set?).
def rg_clock_reading(reading, offset_days, offset_seconds)
  return 0 if @rg_clock_present == 0
  return 1 if reading == RG_CLOCK_PRESENT
  return 0 if @rg_clock_set == 0
  return 0 if !RG_CLOCK_KEEPS_DATE && offset_days == 0 && offset_seconds == 0
  return 1 if reading == RG_CLOCK_SET

  now = @rg_clock_seconds + (offset_days * RG_SECONDS_A_DAY) + offset_seconds
  days = now / RG_SECONDS_A_DAY
  into_day = now - (days * RG_SECONDS_A_DAY)
  year, month, day = rg_date_from_days(days)
  case reading
  when RG_CLOCK_HOUR then into_day / 3600
  when RG_CLOCK_MINUTE then (into_day / 60) % 60
  when RG_CLOCK_SECOND then into_day % 60
  when RG_CLOCK_YEAR then year
  when RG_CLOCK_MONTH then month
  when RG_CLOCK_DAY then day
  when RG_CLOCK_WEEKDAY then (days + 4) % 7 # 1 January 1970 was a Thursday
  else rg_fault("the clock has no reading numbered #{reading}")
  end
end

# Setting the clock (Reference#exec_set_clock): how far the time set is from the clock's own, to
# the whole second, in days and the seconds left over, kept until the game takes the two parts
# into its saved numbers. The clock itself is never changed, and from then on it reads as set.
def rg_clock_set_to(year, month, day, hour, minute, second)
  return if @rg_clock_present == 0

  today = @rg_clock_seconds / RG_SECONDS_A_DAY
  days = rg_days_from_date(year, month, day) - today
  seconds = (hour * 3600) + (minute * 60) + second - (@rg_clock_seconds - (today * RG_SECONDS_A_DAY))
  if seconds < 0
    seconds += RG_SECONDS_A_DAY
    days -= 1
  end
  @rg_clock_kept_days = rg_i32(days)
  @rg_clock_kept_seconds = rg_i32(seconds)
  @rg_clock_set = 1
end

# The days and the seconds rg_clock_set_to kept — or +current+, the game's own number as it was,
# with no clock to have set.
def rg_clock_kept_days(current) = @rg_clock_present != 0 ? @rg_clock_kept_days : current
def rg_clock_kept_seconds(current) = @rg_clock_present != 0 ? @rg_clock_kept_seconds : current
