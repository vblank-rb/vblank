# frozen_string_literal: true

require "fileutils"
require "tmpdir"

module VBlank
  module Live
    # The folder a video is made in (RecordingVideo), beside where the video will be, and removed
    # when the work ends, however it ends.
    #
    # ### A folder left behind
    #
    # A program that is killed (SIGKILL, or the power) removes nothing. So each folder holds a file
    # that names the recording it is for and stays locked while somebody is writing there. The
    # system drops a lock when the last process that holds it ends, and ffmpeg is handed the lock
    # too, so an ffmpeg that outlived its program still holds it. The next video made of the same
    # recording removes a folder left like that: one with that file, naming that recording, not
    # locked, and holding no file this class does not make.
    class VideoWorkFolder
      ENDING = ".writing"
      LOCK = "lock"
      FILES = [LOCK, "pictures.mp4", "sound.pcm", "video.mp4", "ffmpeg.txt"].freeze
      MARK = "vblank video of "

      attr_reader :path

      # Makes a folder beside +video+ for the recording at +recording+, yields it, and removes it.
      def self.open(video, recording)
        recording = File.expand_path(recording)
        remove_abandoned(File.dirname(video), recording)
        path = Dir.mktmpdir(["#{File.basename(video)}.", ENDING], File.dirname(video))
        begin
          File.open(File.join(path, LOCK), "w") do |lock|
            lock.flock(File::LOCK_EX)
            lock.write(MARK, recording)
            lock.flush
            yield new(path, lock)
          end
        ensure
          FileUtils.remove_entry(path, true)
        end
      end

      # Removes the folders in +parent+ that a killed program left for +recording+.
      def self.remove_abandoned(parent, recording)
        Dir.children(parent).each do |name|
          path = File.join(parent, name)
          FileUtils.remove_entry(path) if name.end_with?(ENDING) && abandoned?(path, recording)
        rescue SystemCallError
          next # it is not ours to remove, or it went meanwhile
        end
      end

      # Whether +parent+ still holds a folder for +recording+, whoever writes there.
      def self.left?(parent, recording)
        Dir.children(parent).any? do |name|
          name.end_with?(ENDING) && File.binread(File.join(parent, name, LOCK)) == "#{MARK}#{recording}".b
        rescue SystemCallError
          false # it went meanwhile, or is not one of these
        end
      end

      def self.abandoned?(path, recording)
        return false if File.symlink?(path) || !File.file?(File.join(path, LOCK))

        File.open(File.join(path, LOCK), "r+") do |lock|
          lock.flock(File::LOCK_EX | File::LOCK_NB) &&
            lock.read.b == "#{MARK}#{recording}".b && (Dir.children(path) - FILES).empty?
        end
      end
      private_class_method :abandoned?

      def initialize(path, lock)
        @path = path
        @lock = lock
      end

      def file(name) = File.join(path, name)

      # What Process.spawn is told so that the program it starts holds the lock as well. Windows
      # hands a program started there no files but its input and its two outputs.
      def lock_handed_on = Gem.win_platform? ? {} : { @lock.fileno => @lock.fileno }
    end
  end
end
