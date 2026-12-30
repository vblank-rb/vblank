# frozen_string_literal: true

require "did_you_mean"
require "digest"
require "yaml"

module VBlank
  module Original
    # Something is wrong with the player's copy of the original, or nothing sets where it is. The
    # message says what to set, so a caller that turns this into words for a person rescues this
    # one class.
    class CopyError < StandardError; end

    # Nothing names where the copy is: neither the setting nor the settings file names one. A fresh
    # clone of a game is like this. A build can carry on without the original's data; a test stops,
    # saying what to set (Testing#original_copy). Every other CopyError is a mistake to fix.
    class NotSet < CopyError; end

    # A copy was named and cannot be used: nothing is there, it is the wrong length, its bytes are
    # no release the game knows, it is a release the game does not read, the game's probe refused
    # it, or the settings file that names it cannot be read.
    class WrongCopy < CopyError; end

    # Another path a game names was named and cannot be used (Game#path): nothing is there, a file is
    # there where a folder is wanted or a folder where a file is, or the settings file that names it
    # cannot be read.
    class WrongPath < CopyError; end

    # A shell is built with no copy on the machine, so a port whose code depends on what the copy
    # holds cannot be built as one. While the block runs, every Game answers NotSet whatever names a
    # copy (Shell.build turns that into the words naming the line that asked). Kept per thread, not
    # per Ractor: two threads of one Ractor can build at once, and a shell built on one must not hide
    # the copy from a game built on the other. Each Ractor has threads of its own.
    def self.without_copies
      thread = Thread.current
      before = thread.thread_variable_get(COPIES_HIDDEN_KEY)
      thread.thread_variable_set(COPIES_HIDDEN_KEY, true)
      yield
    ensure
      thread.thread_variable_set(COPIES_HIDDEN_KEY, before)
    end

    COPIES_HIDDEN_KEY = :vblank_copies_hidden

    # Whether a shell is being built on this thread now (Original.without_copies). A call the
    # build works out in Ruby is stopped here (RubyCompiler::MachineReads).
    def self.copies_hidden?
      RubyCompiler::MachineReads.stop_watched_run(RubyCompiler::Source::SHELL_QUESTION)
      Thread.current.thread_variable_get(COPIES_HIDDEN_KEY) == true
    end

    # What an original from a computer names as its platform. An original names any platform: a
    # console's name (Console::KITS), this, or one VBlank does not list (:arcade, :nes).
    COMPUTER = :pc

    # The platform an original is for when its game names none.
    DEFAULT_PLATFORM = :gba

    # The name of VBLANK's own layout (Console::VBLANK_FORMATS), the layout a slot of an original is
    # in where its platform keeps its data in no layout VBlank reads.
    VBLANK_LAYOUT = :vblank

    # What a platform's name is made of: lowercase letters, digits and underscores, a letter first.
    PLATFORM_NAME = /\A[a-z][a-z0-9_]*\z/

    # How many letters a platform's name may differ from a known one's (added, dropped or changed)
    # and still be taken for a typo of it.
    MOST_TYPO_EDITS = 2

    # The platform +platform+ names, as a Symbol. Any name is a platform; a value that is no name is
    # refused.
    #
    # A name close to a known one is refused, unless +new_platform+ says it is meant: one a letter or
    # two from a console's name or COMPUTER, or the same but for case or punctuation (:gbcc, "GBA",
    # :p_c). A typo is not a new platform: its slots would be read in VBlank's own layout, and a slot
    # the original keeps in its console's layout would then show a wrong picture with no error.
    def self.platform_named(platform, new_platform: false)
      named = platform.to_s if platform.is_a?(Symbol) || platform.is_a?(String)
      refuse_platform_close_to_known!(named) if named && !new_platform
      return named.to_sym if named&.match?(PLATFORM_NAME)

      raise ArgumentError, "The original names platform: #{platform.inspect}. A platform is a name. To fix this, give a " \
                           "name of lowercase letters, digits and underscores, like :gba, :ps1, :#{COMPUTER} for a " \
                           "computer game, or :arcade."
    end

    # The platforms VBlank knows by name: each console's, and COMPUTER.
    def self.known_platforms = [*Console::KITS.keys, COMPUTER]

    def self.refuse_platform_close_to_known!(named)
      known_names = known_platforms.map(&:to_s)
      return if known_names.include?(named)

      bare = named.downcase.delete("^a-z0-9")
      nearest = known_names.min_by { |known| DidYouMean::Levenshtein.distance(named, known) }
      meant = known_names.find { |known| bare == known } ||
              (nearest if DidYouMean::Levenshtein.distance(named, nearest) <= MOST_TYPO_EDITS)
      return unless meant

      raise ArgumentError, "platform: :#{named} is not a platform VBlank knows. Did you mean :#{meant}? To fix this, " \
                           "write platform: :#{meant}. If :#{named} is a new platform, add new_platform: true to this line."
    end
    private_class_method :refuse_platform_close_to_known!

    # The layout a slot of an original for +platform+ is read in when it names none: the console's
    # own where VBlank reads it (Console::Kit#original_formats), and VBLANK_LAYOUT for every other
    # platform.
    def self.layout_for(platform) = Console.original_formats_of(platform) ? platform : VBLANK_LAYOUT

    # One file of a copy that is a folder: where it is on this machine, and the file of the release
    # it was accepted as (ReleaseFile).
    FolderFile = Data.define(:path, :release_file)

    # The player's copy, accepted: where it is, the name of its release, its SHA-1 (nil for a
    # folder accepted by a probe, which has no one hash), and the platform of the original it is a
    # copy of (Game#platform). A copy of a release that is several files (Release#files) is a folder,
    # and +files+ are its files in the release's order, each a FolderFile; its SHA-1 is the
    # release's (Release.files_sha1).
    Copy = Data.define(:path, :release, :sha1, :platform, :files) do
      def initialize(path:, release:, sha1:, platform: DEFAULT_PLATFORM, files: nil)
        # The Game that accepts a copy has refused a typo already; a copy only keeps the name.
        super(path:, release:, sha1:, platform: Original.platform_named(platform, new_platform: true), files:)
      end

      # The one release a copy is, as every original names its releases (Game#release_names).
      def release_names = [release]

      # The same one release: a copy accepted is always of a release the game reads.
      def readable_release_names = [release]

      # The copy's release as a Release record. Only the name and SHA-1 are known from a copy of one
      # file; a folder's knows its files too.
      def release_record
        Release.new(name: release, sha1: sha1, md5: nil, size: files&.sum { |file| file.release_file.size }, read: true,
                    files: files&.map(&:release_file))
      end

      # The copy's bytes: the file's, or a folder's files joined in the release's order.
      def read_bytes = files ? files.map { |file| File.binread(file.path) }.join.b : File.binread(path)
    end

    # How another path on this machine is found, the way the copy is: its environment variable, its
    # key in the settings file, whether it is a folder, and what it is, in words for a message
    # ("a checkout of the disassembly").
    PathSetting = Data.define(:setting, :key, :folder, :what) do
      def self.from(entry)
        entry = entry.transform_keys(&:to_sym)
        new(setting: entry.fetch(:setting), key: entry.fetch(:key).to_s, folder: entry.fetch(:folder, false), what: entry.fetch(:what))
      end

      def kind_words = folder ? "a folder" : "a file"
    end

    # What a game made from an original declares about its copy, and the one way to ask for it.
    #
    # No game made from a retail original may ship that original, so each one reads the copy the
    # player already owns. Every such game has to answer the same three questions before it reads a
    # byte: where is the copy, is it the right one, and what does a person do when it is not. A
    # wrong copy is the worst kind of mistake here, because it does not fail: it builds plausible
    # wrong pictures far downstream. So it is refused at the door, by name.
    #
    # What the game supplies:
    #
    #   title:          what to call the game in a message ("Space Pinball")
    #   setting:        the environment variable that names the copy (SPACE_PINBALL_ROM); it wins.
    #                   A relative path there is read from the folder the program runs in.
    #   settings_file:  the game's own YAML file, kept out of git, that names it as well. A relative
    #                   path in it is read from the file's folder. A committed file beside it, the
    #                   same name ending .example.yml, is the template the message points at.
    #   key:            the key in that file ("rom" unless set; "data" for a folder of files, say)
    #   not_set_help:   words of the game's own added to the message when nothing is set: what the
    #                   copy must hold, say
    #   env:            where the setting is looked up (ENV unless set; a test hands its own)
    #   platform:       what the original is for (:gba unless set; :gbc, :snes, :genesis, :ps1, :pc for
    #                   a computer game, or any other name, :arcade). A data pack's slots are read in
    #                   that console's layout where VBlank reads it, and in VBlank's own otherwise (Slot)
    #   new_platform:   true for a new platform whose name is close to a known one (:ps2), which is
    #                   otherwise refused as a typo (Original.platform_named)
    #
    # and one of two ways to accept the copy, or both:
    #
    #   releases:   by digest. A decompilation's versions table as it is read from its file: each
    #               release by name ({"US" => {"sha1" => "9402...", "size" => 1048576}}), or a list
    #               of entries that name themselves ([{"name" => "USA", "sha1" => ...}]). Each has a
    #               SHA-1, and may have an MD5, a size, and "supported" => false for a release the
    #               game knows and does not read. Where every release has a size, a copy no release
    #               is the length of is refused unread; where some lack one, a copy whose digest and
    #               length are no release's is told its length beside the lengths known. A copy of a
    #               release the game does not read is refused naming it.
    #               A release that is several files lists them instead of a SHA-1 and a size:
    #               {"WL6" => {"files" => {"VSWAP.WL6" => {"sha1" => ..., "size" => 1544376}, ...}}}.
    #               Its copy is the folder that holds them, each found without regard to case
    #               and checked by its size and SHA-1, and nothing else in the folder is read.
    #   probe:      by its contents, for a copy that is a folder of files or has no one digest. It is
    #               called with the path and returns the release's name, or nil to refuse the copy.
    #               It may raise WrongCopy itself to say more.
    #
    # With both, the digest alone accepts a copy, and the probe only names one it refuses. A copy
    # whose SHA-1 is no release's is changed, damaged or cut short, and a person cannot tell which
    # release they hold from a SHA-1; the probe reads what the copy says it is (a cartridge's
    # header, which survives most damage) and the refusal names that release: "is the EU release
    # of ..., but it is changed or damaged", or the copy's length beside that release's. A copy
    # the digest accepts is never probed. A probe that cannot tell returns nil, and the refusal is
    # the one releases: gives alone. A copy that is a folder is read only as releases: says.
    #
    # and, for a game that needs more of this machine than its copy (a decompilation's checkout and
    # the assembler that builds it, say), +paths+: each by a name of the game's choosing, with its
    # setting, its key in the same settings file, whether it is a folder, and what it is in words:
    #
    #   paths: { checkout: { setting: "ROCKET_DISASSEMBLY", key: "disassembly", folder: true,
    #                        what: "a checkout of the disassembly" } }
    #
    # Each is found by #path under the same rules as the copy and refused in the same kinds of error.
    class Game
      # Where a path was named: the path, and the setting or settings file that named it.
      Named = Data.define(:path, :named_in)

      attr_reader :title, :setting, :settings_file, :key

      # The platform the original is for: a console's name (:gba, :gbc, :snes, :genesis, :ps1),
      # COMPUTER, or any other name. The Advance unless the game names another.
      attr_reader :platform

      def initialize(title:, setting:, settings_file:, key: "rom", releases: nil, probe: nil, not_set_help: nil, paths: {},
                     env: ENV, platform: DEFAULT_PLATFORM, new_platform: false)
        raise ArgumentError, "#{title}: name releases:, probe:, or both" if releases.nil? && probe.nil?

        @platform = Original.platform_named(platform, new_platform: new_platform)
        @title = title
        @setting = setting
        @settings_file = File.expand_path(settings_file)
        @key = key
        @releases = releases && Releases.new(title: title, list: release_list(releases))
        @probe = probe
        @not_set_help = not_set_help
        @paths = paths.to_h { |name, entry| [name.to_sym, PathSetting.from(entry)] }
        @env = env
      end

      # The releases the game knows (Releases), or nil for a game that accepts its copy by a probe.
      attr_reader :releases

      # The names of the releases the game knows, and of those it reads. A game that accepts its
      # copy by a probe lists none: it knows a release only once it has a copy.
      def release_names = @releases ? @releases.list.map(&:name) : []

      def readable_release_names = @releases ? @releases.readable.map(&:name) : []

      # The accepted copy. NotSet when nothing names where one is, WrongCopy when the one named
      # cannot be used. Inside Original.without_copies it is NotSet whatever is set (a shell build).
      def copy
        raise NotSet, copies_hidden_message if Original.copies_hidden?

        named = named_path(setting, key, WrongCopy)
        raise NotSet, not_set_message if named.nil?
        raise WrongCopy, "#{named.named_in} names #{named.path}. Nothing is there. Correct the path to your copy of #{title}." unless File.exist?(named.path)
        return probed_copy(named.path) unless @releases
        return copy_in_folder(named.path) if File.directory?(named.path) && @releases.list.any?(&:several_files?)

        release, sha1 = release_by_digest(named.path)
        Copy.new(path: named.path, release: release, sha1: sha1, platform: platform)
      end

      # The path the game names +name+ (one of +paths+), found as the copy is. NotSet when nothing
      # sets where it is, WrongPath when what is named is not there or is not the kind it must be.
      def path(name)
        entry = @paths.fetch(name.to_sym) { refuse_unknown_path_name!(name) }
        raise NotSet, copies_hidden_message if Original.copies_hidden?

        named = named_path(entry.setting, entry.key, WrongPath)
        raise NotSet, path_not_set_message(entry) if named.nil?

        refuse_wrong_kind!(named, entry)
        named.path
      end

      # The accepted copy, or nil when nothing names where one is. A copy that is named and wrong
      # raises WrongCopy all the same: that is a mistake to fix, not a machine without the game.
      def copy_if_set
        copy
      rescue NotSet
        nil
      end

      private

      def release_list(releases)
        listed = releases.is_a?(Hash) ? releases.map { |name, facts| Release.from(name, facts) } : releases.map { |facts| Release.from(facts.transform_keys(&:to_s).fetch("name"), facts) }
        raise ArgumentError, "#{title}: releases: names no release that the game reads" if listed.none?(&:read)

        listed
      end

      # Where +setting+ or the settings file's +key+ names a path, or nil when neither does. A settings
      # file that cannot be read is refused as +error+.
      def named_path(setting, key, error)
        from_env = @env[setting].to_s
        return Named.new(path: File.expand_path(from_env), named_in: setting) unless from_env.empty?
        return nil unless File.file?(settings_file)

        named = settings_value(key, error).to_s
        named.empty? ? nil : Named.new(path: File.expand_path(named, File.dirname(settings_file)), named_in: settings_file)
      end

      def settings_value(key, error)
        loaded = YAML.safe_load_file(settings_file)
        loaded.is_a?(Hash) ? loaded[key] : nil
      rescue Psych::Exception => e
        raise error, "#{settings_file} is not YAML that can be read: #{e.message}. Correct the file. " \
                     "It must hold lines like \"#{key}: /path/to/it\"."
      end

      def refuse_unknown_path_name!(name)
        named = @paths.empty? ? "It names no other paths." : "It names #{@paths.keys.map(&:inspect).join(', ')}."
        raise ArgumentError, "#{title} names no path #{name.inspect}. #{named}"
      end

      def refuse_wrong_kind!(named, entry)
        there = entry.folder ? File.directory?(named.path) : File.file?(named.path)
        return if there

        found = File.exist?(named.path) ? "That is not #{entry.kind_words}." : "Nothing is there."
        raise WrongPath, "#{named.named_in} names #{named.path} as #{entry.what}. #{found} It must be #{entry.kind_words}. " \
                         "Correct the path."
      end

      def path_not_set_message(entry)
        ["This needs #{entry.what}. No setting and no settings file names it.",
         "Set #{entry.setting} to its path.", file_step(entry.key, "its path")].join(" ")
      end

      # What to write in the settings file to name a path: from its template beside it, if there is one.
      def file_step(key, what)
        example = settings_file.sub(/\.ya?ml\z/, ".example.yml")
        return "Or copy #{example} to #{settings_file}. Then set #{key}: in it to #{what}." if File.file?(example)

        "Or make #{settings_file} with the line \"#{key}: /path/to/it\"."
      end

      # A copy accepted by the game's probe, hashed when it is one file.
      def probed_copy(path)
        release = @probe.call(path) || raise(WrongCopy, "#{path} is not a copy of #{title} that this game can read. Name a different copy.")
        Copy.new(path: path, release: release, sha1: File.file?(path) ? Digest::SHA1.file(path).hexdigest : nil, platform: platform)
      end

      # The copy in the folder +path+, for a game whose releases are several files: the first
      # release whose every file is there, each file checked by its size and SHA-1.
      def copy_in_folder(path)
        names = Dir.children(path).select { |name| File.file?(File.join(path, name)) }
        match = @releases.match_folder(path, names) do |name|
          FileMeasure.new(size: File.size(File.join(path, name)), sha1: Digest::SHA1.file(File.join(path, name)).hexdigest)
        end
        raise WrongCopy, match.refusal if match.refusal

        release = match.release
        files = release.files.map { |file| FolderFile.new(path: File.join(path, match.spelled.fetch(file.name)), release_file: file) }
        Copy.new(path: path, release: release.name, sha1: release.sha1, platform: platform, files: files)
      end

      # The release the copy at +path+ is, by its length and then its SHA-1 (Releases has the words
      # for a copy that is none the game reads), and that SHA-1.
      def release_by_digest(path)
        raise WrongCopy, "#{path} is a folder. Name the file of your copy of #{title}." unless File.file?(path)

        refusal = @releases.one_file_refusal(path)
        raise WrongCopy, refusal if refusal

        size = File.size(path)
        refusal = @releases.size_refusal(path, size)
        raise WrongCopy, (@probe && @releases.claimed_size_refusal(path, @probe.call(path), size)) || refusal if refusal

        sha1 = Digest::SHA1.file(path).hexdigest
        md5 = Digest::MD5.file(path).hexdigest unless @releases.with_sha1(sha1)
        refusal = @releases.digest_refusal(path, sha1, md5: md5, size: size) { @probe&.call(path) }
        raise WrongCopy, refusal if refusal

        [@releases.with_sha1(sha1).name, sha1]
      end

      def copies_hidden_message
        "This build is a shell, which holds none of #{title}'s data, so it reads no copy of #{title} and no file " \
          "made from one."
      end

      def not_set_message
        ["This needs your copy of #{title}. No setting and no settings file names it.",
         "The copy is not in the repository, because it is not free to give away.",
         "Set #{setting} to the path of your copy.", file_step(key, "the path of your copy"), @not_set_help].compact.join(" ")
      end
    end
  end
end
