# frozen_string_literal: true

module Finlight
  # The most eventId values a stream remembers to drop replays (contract 3.3). When the cache is
  # full the id that was added first is forgotten.
  DEDUPE_CACHE_SIZE = 10_000

  # Remembers eventIds, oldest out first (FIFO: a hit does not refresh the position). One cache
  # belongs to one stream and is safe to use from several threads. Capacity 0 remembers nothing.
  # Internal.
  class EventIdCache
    def initialize(capacity = DEDUPE_CACHE_SIZE)
      @capacity = [capacity, 0].max
      @ids = {}
      @mutex = Mutex.new
    end

    # @return [Boolean] true when the id is new (deliver the frame), false for a duplicate (drop it)
    def add(event_id)
      return true if @capacity.zero?

      @mutex.synchronize do
        next false if @ids.key?(event_id)

        @ids[event_id] = true
        @ids.shift while @ids.size > @capacity
        true
      end
    end

    def size
      @mutex.synchronize { @ids.size }
    end

    def clear
      @mutex.synchronize { @ids.clear }
      nil
    end
  end

  private_constant :EventIdCache
end
