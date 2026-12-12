# Pictures of Pokémon from https://github.com/PokeAPI/sprites.
module PokemonImages
  BASE_URL = "https://raw.githubusercontent.com/PokeAPI/sprites/master/sprites/pokemon/other"

  # The Pokémon that have no file in other/dream-world.
  WITHOUT_SVG = [
    660, 676, 678, 681..683, 685, 687..688, 694..695, 703, 709, 720..721,
    732..733, 736, 738, 751..752, 755, 767..768, 772..774, 776, 781..782,
    784..786, 789..790, 793..799, 801..806, 824..827, 829..830, 832, 836, 845,
    850..853, 862..864, 866..869, 880..884, 888..895, 898..905, 10017, 10025,
    10033..10035, 10037..10058, 10060..10076, 10079..10085, 10087..10090,
    10092..10099, 10102, 10104..10105, 10108..10113, 10116..10122,
    10127..10151, 10153..10161, 10163, 10165..10175, 10179..10183,
    10190..10192, 10195..10249, 10253, 10255, 10264..10271
  ].freeze

  # Newer forms than this have no SVG either.
  LAST_SVG = 10274

  extend self

  # An SVG if there is one, otherwise the official artwork as a PNG.
  def url(id)
    svg?(id) ? "#{BASE_URL}/dream-world/#{id}.svg" : "#{BASE_URL}/official-artwork/#{id}.png"
  end

  def svg?(id)
    id <= LAST_SVG && WITHOUT_SVG.none? { it === id }
  end
end

Default = PokemonImages
