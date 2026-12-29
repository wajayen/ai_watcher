import io,sys
p=r'android\app\src\main\kotlin\com\duanju\duanju_app\MainActivity.kt'
s=open(p,encoding='utf-8').read()
old='''        val mediaInfo = MediaInfo.Builder(url)
            .setContentType(contentType)
            .setStreamType(MediaInfo.STREAM_TYPE_BUFFERED)
            .setMetadata(metadata)
            .setMediaTracks(tracks)
            .apply {
'''
assert old in s
new='''        val isLiveStream = arguments["isLive"] as? Boolean ?: false
        val mediaInfo = MediaInfo.Builder(url)
            .setContentType(contentType)
            .setStreamType(if (isLiveStream) MediaInfo.STREAM_TYPE_LIVE else MediaInfo.STREAM_TYPE_BUFFERED)
            .setMetadata(metadata)
            .setMediaTracks(tracks)
            .apply {
                if (!isLiveStream) {
                    setBufferType(MediaInfo.BufferType.BUFFERED)
                }
'''
s=s.replace(old,new,1)
old2='''            } else if (loadResult.status.isSuccess) {
                client.requestStatus()
'''
assert old2 in s
new2='''            } else if (loadResult.status.isSuccess) {
                (arguments["playbackRate"] as? Number)?.toFloat()?.takeIf { it > 0f }?.let {
                    client.setPlaybackRate(it)
                }
                client.requestStatus()
'''
s=s.replace(old2,new2,1)
open(p,'w',encoding='utf-8').write(s)
sys.stdout.buffer.write('MainActivity patched\n'.encode('utf-8'))
