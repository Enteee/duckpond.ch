source 'https://rubygems.org'
gem 'jekyll'
gem 'jekyll-paginate'
gem 'jekyll-feed'
gem 'jekyll-sitemap'
gem 'jekyll-responsive-image'
gem 'jekyll-minifier'
gem 'jekyll-redirect-from'
gem 'jekyll-seo-tag'

# Ruby 3.4 removed `observer` from the default gems; rmagick (via
# jekyll-responsive-image) still requires it, so it must be declared.
gem 'observer'

# Same story for `bigdecimal`, which liquid requires. It used to arrive as
# somebody else's transitive dependency, so the Gemfile got away without it
# until a `bundle update` stopped pulling it in and the build died with
# "cannot load such file -- bigdecimal".
gem 'bigdecimal'
