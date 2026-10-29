# frozen_string_literal: true
# await: available_specs, ensure_loaded, find_all

##
# The global rubygems pool represented via the traditional
# source index.

class Gem::Resolver::IndexSet < Gem::Resolver::Set
  def initialize(source = nil) # :nodoc:
    super()

    @f =
      if source
        sources = Gem::SourceList.from [source]

        Gem::SpecFetcher.new sources
      else
        Gem::SpecFetcher.fetcher
      end

    @all = Hash.new {|h,k| h[k] = [] }

    # Opal: upstream fetches the whole available_specs list in the
    # constructor; that read now awaits the network, and a constructor
    # cannot await, so the list loads once, lazily, from find_all.
    @loaded = false

    @specs = {}
  end

  ##
  # Return an array of IndexSpecification objects matching
  # DependencyRequest +req+.

  def find_all(req)
    res = []

    return res unless @remote

    ensure_loaded

    name = req.dependency.name

    @all[name].each do |uri, n|
      next unless req.match? n, @prerelease
      res << Gem::Resolver::IndexSpecification.new(
        self, n.name, n.version, uri, n.platform
      )
    end

    res
  end

  private

  # Opal: the constructor's fetch, moved to an awaited step. available_specs
  # already collects per-source problems in its second answer, so this, like
  # upstream's constructor, does not raise on a dead source.
  def ensure_loaded
    return if @loaded

    list, errors = @f.available_specs :complete

    @loaded = true

    @errors.concat errors

    list.each do |uri, specs|
      specs.each do |n|
        @all[n.name] << [uri, n]
      end
    end
  end

  public

  def pretty_print(q) # :nodoc:
    q.group 2, "[IndexSet", "]" do
      q.breakable
      q.text "sources:"
      q.breakable
      q.pp @f.sources

      q.breakable
      q.text "specs:"

      q.breakable

      names = @all.values.flat_map do |tuples|
        tuples.map do |_, tuple|
          tuple.full_name
        end
      end

      q.seplist names do |name|
        q.text name
      end
    end
  end
end
