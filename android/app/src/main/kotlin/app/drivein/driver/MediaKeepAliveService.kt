package app.drivein.driver

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder

/**
 * Media-playback foreground service — the "real music app" version of
 * the One UI Doze keepalive (2026-08-12).
 *
 * The bare-AudioTrack attempt (a silent loop with no MediaSession and
 * no media FGS type) was still frozen after 1.3 min in the stationary
 * test. Apps that actually survive One UI (Spotify et al.) register as
 * media playback the full way:
 *   1. a foreground service declared foregroundServiceType=mediaPlayback,
 *   2. an active MediaSession in STATE_PLAYING, and
 *   3. actual audio rendering.
 * That trio is what earns the process the "playing media" importance
 * the OEM battery manager refuses to freeze. This service does all
 * three. The audio is an inaudible looping tone (~-80 dB, non-zero so
 * the HAL doesn't drop it as silence) and requests NO audio focus, so
 * the driver's own music / nav / calls are untouched.
 *
 * Lifecycle: started/stopped by MainActivity in lockstep with the trip
 * CPU wake lock, so it runs only during an active trip.
 */
class MediaKeepAliveService : Service() {
    private var track: AudioTrack? = null
    private var session: MediaSession? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startAsForeground()
        startMediaSession()
        startSilentAudio()
        return START_STICKY
    }

    private fun startAsForeground() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            val ch = NotificationChannel(
                CHANNEL_ID, "Trip recording",
                NotificationManager.IMPORTANCE_LOW,
            ).apply { setShowBadge(false) }
            nm.createNotificationChannel(ch)
        }
        val notif: Notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("DriveIn")
            .setContentText("Recording your trip")
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(
                NOTIF_ID, notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            )
        } else {
            startForeground(NOTIF_ID, notif)
        }
    }

    private fun startMediaSession() {
        if (session != null) return
        session = MediaSession(this, "DriveInKeepAlive").apply {
            setPlaybackState(
                PlaybackState.Builder()
                    .setActions(
                        PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE,
                    )
                    .setState(PlaybackState.STATE_PLAYING, 0L, 1.0f)
                    .build(),
            )
            isActive = true
        }
    }

    private fun startSilentAudio() {
        if (track != null) return
        try {
            val sampleRate = 44100
            val numSamples = sampleRate // 1 s → seamless loop
            val samples = ShortArray(numSamples)
            val freq = 50.0 // integer cycles in 1 s → seamless
            val amp = 3.0    // ~-80 dB, inaudible but non-zero
            for (i in 0 until numSamples) {
                samples[i] =
                    (amp * kotlin.math.sin(2.0 * Math.PI * freq * i / sampleRate))
                        .toInt().toShort()
            }
            val t = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build(),
                )
                .setBufferSizeInBytes(numSamples * 2)
                .setTransferMode(AudioTrack.MODE_STATIC)
                .build()
            t.write(samples, 0, numSamples)
            t.setLoopPoints(0, numSamples, -1)
            t.play()
            track = t
        } catch (e: Exception) {
            track = null
        }
    }

    override fun onDestroy() {
        track?.let {
            try { it.stop() } catch (_: Exception) {}
            try { it.release() } catch (_: Exception) {}
        }
        track = null
        session?.let {
            it.isActive = false
            it.release()
        }
        session = null
        if (Build.VERSION.SDK_INT >= 24) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        super.onDestroy()
    }

    companion object {
        const val CHANNEL_ID = "drivein_trip_media"
        const val NOTIF_ID = 4711
    }
}
