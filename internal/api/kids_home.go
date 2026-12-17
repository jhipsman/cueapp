package api

// A kids' Home: a profile whose age limit is PG or lower (TV-PG, G...)
// gets rows made for it at the top (family films, animated films, kids'
// shows), and no Top 10s from the grown-up services.

// kidsProfile says whether an age limit makes a profile a young child's.
func kidsProfile(limit string) bool {
	r := ratingRank[limit]
	return r > 0 && r <= ratingRank["PG"]
}

var kidsShelves = []watchShelf{
	movieGenreShelf("kids-family", "Family films", 10751),
	movieGenreShelf("kids-animated", "Animated films", 16),
	showGenreShelf("kids-shows", "Kids' shows", 10762),
	showGenreShelf("kids-family-shows", "Family shows", 10751),
	showGenreShelf("kids-cartoons", "Cartoons", 16),
}
