# frozen_string_literal: true

require "open3"
require "tmpdir"

# A web build's page, played in node with a stand-in for the browser
# (test/lowering/js/vblank/ir/backends/js/page_harness.js, which says what each step does), and the two
# small games the page's tests play on it. `include WebPage` in a test of the page or of
# createGame.
module WebPage
  HARNESS = VBlank.root.join("test", "lowering", "js", "vblank", "ir", "backends", "js", "page_harness.js").to_s

  # Right moves the square, a pixel a frame.
  private def walking_game
    VBlank.game "PAGE <&>", consoles: %i[gba] do
      screen :bitmap
      x = 0
      game_loop do
        x += 1 if held(:right)
        clear_screen :black
        draw_rect_at x, 20, 4, 4, :green
      end
    end
  end

  # The square moves a pixel every frame, so the picture says how many frames were played.
  private def ticking_game
    VBlank.game "TICKING", consoles: %i[gba] do
      screen :bitmap
      x = 0
      game_loop do
        x += 1
        clear_screen :black
        draw_rect_at x, 20, 4, 4, :green
      end
    end
  end

  # +game+'s page, written by the default template or by one whose text is +template+.
  private def built_page(game = walking_game, template: nil)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "page.html")
      options = {}
      if template
        options[:template] = File.join(dir, "page.html.erb")
        File.binwrite(options[:template], template)
      end
      VBlank::IR::Backends::JS.new.build_page(game, path, err: nil, **options)
      File.binread(path).force_encoding(Encoding::UTF_8) # the page as built, byte for byte
    end
  end

  # +game+ as a page builds it, with the players a computer seats.
  private def computer_program(game) = game.checked_program(err: nil, console: game.consoles.first, for_computer: true)

  # A page with the menu over +game+, around a createGame of its own. +before+ is script run before
  # the game is made (what a browser kept from an earlier visit), and +more+ more of its options.
  private def page_with_menu(game = walking_game, more: "", before: "")
    factory, = VBlank::IR::Backends::JS.new.factory_and_data_file(computer_program(game), title: game.title, menu: game.menu?)
    <<~HTML
      <!doctype html>
      <canvas id="one" width="240" height="160"></canvas>
      <script>
      (function () {
      "use strict";
      #{before}
      #{factory}
      window.games = [createGame({ canvas: document.getElementById("one"), menu: true #{more} })];
      })();
      </script>
    HTML
  end

  # What the harness printed for +steps+ (one a line), played on +game+'s page — or on +html+, a
  # page written by hand, with +beside+ ({ name => text }) the files it loads from beside it.
  # +focused+ false starts the window without the keyboard, as a page in a frame on another site;
  # +pointer+ is what the screen is pointed at with: :mouse, :finger (a phone) or :touch_and_mouse
  # (a laptop with a touch screen, where the mouse is the main one). +browser+ is more of what the
  # stand-in browser is told about itself (see page_harness.js): "no-worklet" for a page that is not
  # a secure context, "refuse-worklet" for a content security policy that refuses a worklet's code.
  private def played_page(steps, game = walking_game, template: nil, focused: true, pointer: :mouse, html: nil,
                          beside: {}, browser: [])
    Dir.mktmpdir do |dir|
      path = File.join(dir, "page.html")
      File.binwrite(path, html || built_page(game, template: template))
      beside.each { |name, text| File.binwrite(File.join(dir, name), text) }
      screen = { mouse: nil, finger: "touchscreen", touch_and_mouse: "touch-and-mouse" }.fetch(pointer)
      flags = [("unfocused" unless focused), screen, *browser].compact
      out, said, status = Open3.capture3("node", HARNESS, path, *flags, stdin_data: steps.join("\n"))
      assert status.success?, said
      out.lines(chomp: true)
    end
  end

  # The Advance's buttons, the one console these pages are built as.
  private def advance_buttons = VBlank::Console.described(:gba).buttons

  # A square lit along the top of the screen for each of the console's buttons held, in
  # IR::Buttons::NAMES order, so one picture says which are held.
  private def buttons_game
    buttons = advance_buttons
    VBlank.game "BUTTONS", consoles: %i[gba] do
      screen :bitmap
      game_loop do
        clear_screen :black
        buttons.each_with_index { |button, i| fill_rect i * 10, 0, 8, 8, :white if held(button) }
      end
    end
  end

  private def pictures_in(lines) = lines.grep(/\Apicture /).map { |line| line.split(" ", 2).last.split(",").map(&:to_i) }

  # Two pictures the same, or a failure saying how many pixels differ and where the first is,
  # rather than both screens in full.
  private def assert_same_picture(want, got, moment)
    differ = want.each_index.reject { |i| want[i] == got[i] }
    first = differ.first
    assert_empty differ, "the page's picture #{moment} differs from the one expected at #{differ.size} pixels, " \
                         "first at (#{first.to_i % 240}, #{first.to_i / 240})"
  end
end
