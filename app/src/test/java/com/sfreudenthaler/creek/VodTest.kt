package com.sfreudenthaler.creek

import okhttp3.OkHttpClient
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** On Demand parsing. Android only for now; move these to /fixtures when the Apple app parses them too. */
class VodTest {
    private fun title(kind: VodKind, json: String) = parseTitle(kind, JSONObject(json))

    @Test fun titlesAreLenient() {
        assertEquals(
            Title(VodKind.MOVIE, 7, "Heat", "http://p/7.jpg", "7.9", "mkv"),
            title(VodKind.MOVIE, """{"stream_id":"7","name":"Heat","stream_icon":"http://p/7.jpg","rating":7.94,"container_extension":"mkv"}"""),
        )
        assertEquals(
            Title(VodKind.SERIES, 8, "Untitled", null, null, "mp4"),
            title(VodKind.SERIES, """{"series_id":8,"name":null,"cover":"","rating":"0"}"""),
        )
        assertNull(title(VodKind.MOVIE, """{"name":"no id"}"""))
    }

    @Test fun seriesEpisodesInOrder() {
        val d = parseSeriesDetails(
            """{"info":{"plot":"P","releaseDate":"2019-04-01","backdrop_path":["http://b"]},"episodes":{
              "0":[{"id":"1","episode_num":1,"title":"Special","season":0}],
              "2":[{"id":"30","episode_num":"1","season":2,"container_extension":"mkv","info":[]}],
              "1":[{"id":"21","episode_num":2,"info":{"plot":"x","duration_secs":"1500"}},{"id":20,"episode_num":1},{"title":"no id"}]}}""",
        )
        assertEquals(listOf(20, 21, 30, 1), d.episodes.map { it.id })
        assertEquals(listOf(1, 1, 2, 0), d.episodes.map { it.season })
        assertEquals("Episode 1", d.episodes[0].name)
        assertEquals(1500, d.episodes[1].durationSecs)
        assertEquals("2019", d.year)
        assertEquals("http://b", d.backdrop)
        // Seasons as a plain array, and nothing at all.
        assertEquals(listOf(5), parseSeriesDetails("""{"info":[],"episodes":[[{"id":5}]]}""").episodes.map { it.id })
        for (body in listOf("", "[]", "<html>", """{"episodes":[]}""")) assertTrue(parseSeriesDetails(body).episodes.isEmpty())
    }

    @Test fun movieDetailsWithoutInfo() {
        assertEquals(Details(null, null, null, 0, null), parseMovieDetails("""{"info":[],"movie_data":{}}"""))
    }

    @Test fun searchIgnoresCaseAccentsAndPunctuation() {
        assertEquals("spider man lete", searchable(" Spider-Man: L'Été! "))
        assertEquals("", searchable("%_?"))
    }

    @Test fun urls() {
        val x = Xtream(Account("http://h:80", "u/1", "p 2"), OkHttpClient())
        assertEquals("http://h/movie/u%2F1/p%202/7.mkv", x.vodUrl(VodKind.MOVIE, 7, "mkv"))
        assertEquals("http://h/series/u%2F1/p%202/9.mp4", x.vodUrl(VodKind.SERIES, 9, "mp4"))
    }

    @Test fun resumePoint() {
        assertFalse(isFinished(94, 100)); assertTrue(isFinished(95, 100)); assertFalse(isFinished(95, 0))
        val eps = (1..3).map { Episode(it, 1, it, "", "mp4", null, 0) }
        fun saw(id: Int, done: Boolean) = Watched(Title(VodKind.SERIES, 1, "", null, null, "mp4"), id, null, 0, 0, done)
        assertEquals(0, nextEpisode(eps, emptyList()))
        assertEquals(1, nextEpisode(eps, listOf(saw(2, false), saw(3, true))))
        assertEquals(2, nextEpisode(eps, listOf(saw(2, true))))
        assertEquals(0, nextEpisode(eps, listOf(saw(3, true))))
        assertEquals(0, nextEpisode(eps, listOf(saw(99, false)))) // dropped by the panel
    }
}
