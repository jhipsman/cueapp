package app.cue.tv

import app.cue.tv.home.Pictures
import org.junit.Assert.assertEquals
import org.junit.Test

// Pictures are asked for at the smallest TMDB width that fills their place,
// never wider than the server named, and other addresses are left alone.
class PicturesTest {
    private val poster = "https://image.tmdb.org/t/p/w500/abc.jpg"
    private val backdrop = "https://image.tmdb.org/t/p/w1280/def.jpg"

    @Test fun aPosterIsAskedForAtItsSize() {
        assertEquals("https://image.tmdb.org/t/p/w342/abc.jpg", Pictures.fit(poster, 336)) // 112 dp at xhdpi
        assertEquals("https://image.tmdb.org/t/p/w185/abc.jpg", Pictures.fit(poster, 168))
    }

    @Test fun aBackdropIsAskedForAtItsSize() {
        assertEquals("https://image.tmdb.org/t/p/w780/def.jpg", Pictures.fit(backdrop, 672))
        assertEquals("https://image.tmdb.org/t/p/w1280/def.jpg", Pictures.fit(backdrop, 1920)) // full screen: as named
    }

    @Test fun neverWiderThanNamed() {
        assertEquals(poster, Pictures.fit(poster, 700))
        assertEquals("https://image.tmdb.org/t/p/w1280/x.jpg", Pictures.fit("https://image.tmdb.org/t/p/original/x.jpg", 1100))
        assertEquals("https://image.tmdb.org/t/p/original/x.jpg", Pictures.fit("https://image.tmdb.org/t/p/original/x.jpg", 2000))
    }

    @Test fun otherAddressesAreLeftAlone() {
        val own = "http://192.168.1.5:8264/api/thumb?u=x"
        assertEquals(own, Pictures.fit(own, 100))
    }

    @Test fun onlyUpgradeLargeTrustedBackdropsWithRoomToDecode() {
        val original = "https://image.tmdb.org/t/p/original/def.jpg"
        assertEquals(original, Pictures.upgrade(backdrop, 1920, 256, false))
        assertEquals(original, Pictures.upgrade(backdrop, 3840, 512, false))
        assertEquals(null, Pictures.upgrade(backdrop, 1280, 512, false))
        assertEquals(null, Pictures.upgrade(backdrop, 3840, 256, false))
        assertEquals(null, Pictures.upgrade(backdrop, 3840, 512, true))
        assertEquals(null, Pictures.upgrade(poster, 3840, 512, false))
        assertEquals(null, Pictures.upgrade("https://other.test/t/p/w1280/a", 3840, 512, false))
    }
}
