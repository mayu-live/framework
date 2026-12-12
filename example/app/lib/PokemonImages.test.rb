PokemonImages = import("./PokemonImages")

def test_prefers_svgs
  assert(PokemonImages.url(25).end_with?("/other/dream-world/25.svg"))
  assert(PokemonImages.url(10274).end_with?("/other/dream-world/10274.svg"))
end

def test_uses_the_official_artwork_without_an_svg
  [660, 682, 10264, 10275, 10400].each do |id|
    assert(PokemonImages.url(id).end_with?("/other/official-artwork/#{id}.png"))
  end
end
