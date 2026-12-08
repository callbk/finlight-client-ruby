# frozen_string_literal: true

module Finlight
  # The filters of articles.search, stream and raw_stream (contract 2.2), as the keyword names the
  # methods take, in the order of the contract kit. The wire name of each is its camelCase form.
  ARTICLE_FILTER_KEYS = %i[query sources opt_in_sources exclude_sources source_types exclude_source_types
                           languages tickers countries categories has_content roles min_relevance sectors
                           company_countries exchanges event_types event_directions min_importance].freeze

  # The subset raw_stream takes (contract 3.2): raw articles are delivered before tagging.
  RAW_FILTER_KEYS = %i[query sources exclude_sources source_types exclude_source_types languages].freeze
end
