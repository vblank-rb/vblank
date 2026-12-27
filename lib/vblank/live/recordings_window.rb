# frozen_string_literal: true

require "fileutils"

module VBlank
  module Live
    # Where the recordings screen (RecordingsScreen) is shown, for as long as the game's window
    # (Live::SDL) is up: a window of its own in front of the game's, or, in fullscreen and where
    # the system will not tie a window to the game's, over the game. All that is about windows,
    # their events and the folder is here; the screen knows only the size it is drawn at. It keeps
    # the video being made (VideoMaker) when the screen or the game goes.
    #
    # ### Keys held as a window opens or shuts
    #
    # A desktop can give the window that comes up a press for a key that is down already. So as
    # the screen opens or shuts, every key and gamepad button down counts again only once it has
    # been let go.
    class RecordingsWindow
      WIDTH = 720 # Points across and down the window opens at
      HEIGHT = 480
      SMALLEST_WIDTH = 320 # The least it can be resized to
      SMALLEST_HEIGHT = 240
      WINDOW_ID_AT = 16   # Where in a key's, a mouse's and a window's event the window's number is
      BUTTON_AT = 24      # Where in a click's event the mouse's button is (1 byte)
      MAIN_BUTTON = 1     # SDL's number for the left button of a right-handed mouse
      CLICK_AT = 28       # Where in a click's event the place is: two floats, in points
      WHEEL_AT = 28       # Where in a wheel's event how far it turned up is: a float

      # The screen, nil before it is first shown.
      attr_reader :screen

      # +sdl+ is Live::SDL's binding and +parent+ the game's window. The rest are what that window
      # does for this one: +tie+ makes a new window the game window's child, giving false where it
      # cannot; +density+ gives a window's pixels a point; +present+ puts a renderer's picture up;
      # +open_url+ opens an address, giving false where it cannot; +notice+ shows the player a
      # line; +start_video+ starts a job (VideoJob) for a recording's path, a game's Ruby and its
      # data pack.
      def initialize(sdl, parent:, tie:, density:, present:, open_url:, notice:, start_video:)
        @sdl = sdl
        @parent = parent
        @tie = tie
        @density = density
        @present = present
        @open_url = open_url
        @notice = notice
        @start_video = start_video
        @videos = VideoMaker.new
        @screen = @game = @recorder = nil
        @window = @renderer = @painter = nil
        @keys_down = {}
        @keys_held_over = {}
        @pads_down = {}
        @pads_held_over = {}
      end

      # Shows the screen over +game+'s recordings, those of +recorder+ (InputRecorder).
      # +record_key+ is the name of the key that starts one, nil for none.
      def show(game:, recorder:, record_key:, fullscreen:)
        unless @screen && @game.equal?(game) && @recorder.equal?(recorder)
          withdraw
          @game = game
          @recorder = recorder
          @screen = build_screen(record_key)
        end
        @screen.open
        open_window unless fullscreen || @window
        hold_over
      end

      def open? = !!@screen&.open?

      # Whether the screen is drawn over the game, having no window.
      def overlay? = @window.nil?

      # The number SDL gives the screen's window, nil with no window.
      def window_id = (@sdl.SDL_GetWindowID(@window) if @window)

      # Whether the window must come back without waiting for a button.
      def busy? = @videos.busy? || !!@screen&.busy?

      # A little work: a row read, a video that has ended taken and told of.
      def tick
        @screen ? @screen.tick : @videos.tick
        news = @videos.take_news
        @notice.call(news) if news && !open?
      end

      # One event of SDL's: true where it is taken here, false for what the game's window reads
      # as ever. While the screen is open a key or a click in the game's window, which is behind
      # it, does nothing.
      def read(type, event)
        case type
        when SDL::EVENT_KEY_DOWN then read_key(event)
        when SDL::EVENT_KEY_UP then release_key(event)
        when SDL::EVENT_WINDOW_CLOSE_REQUESTED then read_close(event)
        when SDL::EVENT_MOUSE_BUTTON_DOWN then read_click(event)
        when SDL::EVENT_MOUSE_WHEEL then read_wheel(event)
        else false
        end
      end

      # Gamepad +id+'s button +button+ (SDL's number) went down: true where it is not the game's
      # window's to read.
      def press_pad(id, button)
        @pads_down[[id, button]] = true
        return true if @pads_held_over[[id, button]]
        return false unless open?

        if SDL::PAD_OPENERS.include?(button) then @screen.close
        elsif SDL::PAD_MENU_KEYS.key?(button) then @screen.press(SDL::PAD_MENU_KEYS[button])
        end
        after_input
        true
      end

      def release_pad(id, button)
        @pads_down.delete([id, button])
        @pads_held_over.delete([id, button])
      end

      # Opens the folder of +recorder+'s recordings in the system's file manager.
      def open_folder(recorder)
        folder = recorder.folder
        FileUtils.mkdir_p(folder)
        # Windows can hand the folder over with backslashes, and an address has only slashes.
        path = File::ALT_SEPARATOR ? folder.tr(File::ALT_SEPARATOR, "/") : folder
        path = "/#{path}" unless path.start_with?("/")
        escaped = path.b.gsub(%r{[^A-Za-z0-9/_.~:-]}n) { |letter| format("%%%02X", letter.ord) }
        @notice.call("The folder cannot be opened: #{folder}") unless @open_url.call("file://#{escaped}")
      rescue SystemCallError => e
        @notice.call("The folder of recordings cannot be made: #{e.message}")
      end

      # The screen's boxes and words for the game's window, where it is drawn over the game.
      def drawing(width:, height:, density:) = @screen.drawing(width: width, height: height, density: density)

      # Draws the screen into its window, where it has one.
      def redraw
        return unless @window && open?

        size = Fiddle::Pointer.malloc(8, Fiddle::RUBY_FREE)
        @sdl.SDL_GetRenderOutputSize(@renderer, size, size + 4)
        width, height = size[0, 8].unpack("l2")
        @sdl.SDL_SetRenderDrawColor(@renderer, 0, 0, 0, 255)
        @sdl.SDL_RenderClear(@renderer)
        density = @density.call(@window)
        @painter.paint(@screen.drawing(width: width, height: height, density: density), density)
        @present.call(@renderer)
      end

      # The screen and its window go; a video being made goes on.
      def withdraw
        @screen&.close
        hide
        @screen = @game = @recorder = nil
      end

      private

      def build_screen(record_key)
        game = @game
        recorder = @recorder
        list = RecordingList.new(recorder.folder, digest: game.build_digest, source_digest: game.source_digest) { (recorder.path if recorder.recording?) }
        RecordingsScreen.new(
          list: list, record_key: record_key, videos: @videos, open_folder: -> { open_folder(recorder) },
          start_video: ->(path) { start_video_of(path) }
        )
      end

      # Starts the video of the recording at +path+, with the running game or the game kept from
      # when it was recorded (KeptGames.choose).
      def start_video_of(path)
        recording = InputRecording.read(path)
        KeptGames.refuse_changed_pack!(recording, @game.handed_digest)
        chosen = KeptGames.choose(recording, folder: @recorder.folder, running: @game.source_digest,
                                             build_matches: recording.digest == @game.build_digest)
        unless chosen
          raise RecordingVideo::Failed, "This recording was made on another version of the game, so no video can be made of it."
        end

        kept = chosen != :running
        @start_video.call(path, kept ? chosen : @game.source, @game.handed_file, kept)
      rescue InputRecording::Unreadable, SystemCallError
        raise RecordingVideo::Failed, "This recording cannot be read, so no video can be made of it."
      end

      def read_key(event)
        key = event[SDL::KEY_SCANCODE_AT, 4].unpack1("L")
        @keys_down[key] = true
        return true if @keys_held_over[key]
        return false unless open?

        press_key(key, event[SDL::KEY_REPEAT_AT, 1].unpack1("C").nonzero?) if takes?(event)
        true
      end

      def press_key(key, repeat)
        does = key == SDL::ESCAPE ? :close : SDL::MENU_KEYS[key]
        return unless does
        return if repeat && %i[enter close].include?(does)

        @screen.press(does)
        after_input
      end

      def release_key(event)
        key = event[SDL::KEY_SCANCODE_AT, 4].unpack1("L")
        @keys_down.delete(key)
        @keys_held_over.delete(key)
        false
      end

      def read_close(event)
        return false unless open? && own_event?(event)

        @screen.close
        after_input
        true
      end

      def read_click(event)
        return false unless open?

        if takes?(event) && event[BUTTON_AT, 1].unpack1("C") == MAIN_BUTTON
          x, y = event[CLICK_AT, 8].unpack("e2")
          density = @density.call(@window || @parent)
          @screen.click(x * density, y * density)
          after_input
        end
        true
      end

      def read_wheel(event)
        return false unless open?

        turned = event[WHEEL_AT, 4].unpack1("e")
        @screen.wheel(turned.positive? ? -1 : 1) if takes?(event) && !turned.zero?
        true
      end

      # Whether +event+ is for the screen: its own window's, or any where it has none.
      def takes?(event) = overlay? || own_event?(event)

      def own_event?(event) = !overlay? && event[WINDOW_ID_AT, 4].unpack1("L") == window_id

      # Where the screen has just been shut, its window goes and the game's comes to the front.
      def after_input
        return if open?

        hide
        hold_over
        @sdl.SDL_RaiseWindow(@parent)
      end

      def hold_over
        @keys_held_over.merge!(@keys_down)
        @pads_held_over.merge!(@pads_down)
      end

      def hide
        return unless @window

        @painter.destroy
        @sdl.SDL_DestroyRenderer(@renderer)
        @sdl.SDL_DestroyWindow(@window)
        @window = @renderer = @painter = nil
      end

      def open_window
        window = @sdl.SDL_CreateWindow(RecordingsScreen::TITLE, WIDTH, HEIGHT,
                                       SDL::WINDOW_RESIZABLE | SDL::WINDOW_HIGH_PIXEL_DENSITY)
        return if window.null?

        renderer = @sdl.SDL_CreateRenderer(window, nil) if @tie.call(window)
        return @sdl.SDL_DestroyWindow(window) if renderer.nil? || renderer.null?

        @sdl.SDL_SetWindowMinimumSize(window, SMALLEST_WIDTH, SMALLEST_HEIGHT)
        @sdl.SDL_SetRenderDrawBlendMode(renderer, SDL::BLENDMODE_BLEND)
        @window = window
        @renderer = renderer
        @painter = SDLPainter.new(@sdl, renderer)
      end
    end
  end
end
