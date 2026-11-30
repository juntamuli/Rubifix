# frozen_string_literal: true

module Rubifix
  module Web
    # Structured API error carrying a machine-readable error code and HTTP status.
    class ApiError < StandardError
      attr_reader :code, :http_status

      def initialize(code, message, http_status: 400)
        @code = code
        @http_status = http_status
        super(message)
      end
    end
  end
end
