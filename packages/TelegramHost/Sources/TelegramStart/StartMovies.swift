#if os(Linux)
import MediaDecodeXPC
import PlatformServices

/// The encoders that the program hands to the camera and the film writer of the Linux host: round video messages and stories are written with them.
public enum StartMovies {
    public static func encoders() -> PlatformMovieEncoders {
        MediaEncoders.movies()
    }
}
#endif
