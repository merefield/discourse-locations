# frozen_string_literal: true

module PageObjects
  module Pages
    class TopicMap < PageObjects::Pages::Base
      def visit_general
        page.visit("/map")
        self
      end

      def visit_category(category, filter: nil, scope: nil)
        path = "/c/#{category.slug}/#{category.id}"
        path = "#{path}/#{scope}" if scope
        path = "#{path}/l/#{filter}" if filter

        page.visit(path)
        self
      end

      def has_map?
        page.has_css?(".map-component.map-container", wait: 10) &&
          page.has_css?(".locations-map .leaflet-container", wait: 10)
      end

      def has_load_error?
        page.has_css?(
          ".locations-map__error",
          text: I18n.t("js.map.load_error")
        )
      end

      def has_no_load_error?
        page.has_no_css?(".locations-map__error")
      end

      def retry_loading
        page.find(".locations-map__retry").click
      end

      def has_marker_count?(count)
        page.has_css?(".leaflet-marker-icon", count: count, wait: 10)
      end

      def has_topic_tooltip?(title)
        page.has_css?(".topic-title-map-tooltip", text: title, wait: 10)
      end

      def has_no_topic_tooltip?(title)
        page.has_no_css?(".topic-title-map-tooltip", text: title, wait: 10)
      end
    end
  end
end
