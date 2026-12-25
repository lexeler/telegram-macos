#if os(Linux)
import MediaDecodeXPC
import PlatformServices

public enum StartMovies {
    public static func encoders() -> PlatformMovieEncoders {
        MediaEncoders.movies()
    }
}
#endif
