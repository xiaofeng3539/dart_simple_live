package com.simplelive.interpolationlab;

import android.app.Activity;
import android.os.Bundle;
import android.os.Build;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.media.MediaExtractor;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.media.Image;
import android.net.Uri;
import android.util.Log;
import android.widget.*;
import org.json.*;
import java.io.*;
import java.nio.ByteBuffer;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class MainActivity extends Activity {
    static { System.loadLibrary("rife_probe"); }
    private static native long openEngine(String model);
    private static native double interpolate(long handle, Bitmap a, Bitmap b, Bitmap out);
    private static native String gpuName(long handle);
    private static native void closeEngine(long handle);
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private volatile boolean cancelled;
    private boolean busy;
    private TextView status;
    private ImageView preview;
    private Button synthetic, select;
    private float displayHz;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        displayHz = getWindowManager().getDefaultDisplay().getRefreshRate();
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        layout.setPadding(24, 32, 24, 24);
        status = new TextView(this);
        status.setText("独立 RIFE 推理探针（不是直播播放器）\n1080P 相邻帧→中间帧；不会将推理吞吐当成实际播放帧率。\n当前屏幕：" + displayHz + "Hz\n先合成图案测上限，也可选择本地1080P60视频测相邻解码帧。");
        layout.addView(status);
        synthetic = new Button(this); synthetic.setText("测试1080P合成图案（12次）");
        synthetic.setOnClickListener(v -> start(null)); layout.addView(synthetic);
        select = new Button(this); select.setText("选择1080P60视频测试");
        select.setOnClickListener(v -> {
            Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT); i.setType("video/*");
            i.addCategory(Intent.CATEGORY_OPENABLE); startActivityForResult(i, 1);
        }); layout.addView(select);
        preview = new ImageView(this); preview.setAdjustViewBounds(true);
        layout.addView(preview, new LinearLayout.LayoutParams(-1, 0, 1));
        setContentView(layout);
        // Explicit automation entry for synthetic microbenchmark only, no fabricated video results.
        if (getIntent().getBooleanExtra("synthetic", false)) start(null);
    }
    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == 1 && result == RESULT_OK && data != null) start(data.getData());
    }
    private void start(Uri uri) {
        if (busy) return;
        busy = true; cancelled = false; synthetic.setEnabled(false); select.setEnabled(false);
        worker.execute(() -> {
            long engine = 0; Bitmap[] frames = null; Bitmap output = null;
            try {
                long started = System.nanoTime();
                File old = new File(getFilesDir(), "result.json");
                if (old.exists() && !old.delete()) throw new IOException("旧测试结果清理失败");
                JSONObject source = new JSONObject();
                frames = uri == null ? patterns() : decodePair(uri, source);
                source.put("kind", uri == null ? "synthetic_pair" : "decoded_video_pair");
                source.put("width", frames[0].getWidth()); source.put("height", frames[0].getHeight());
                if (cancelled) return;
                output = Bitmap.createBitmap(frames[0].getWidth(), frames[0].getHeight(), Bitmap.Config.ARGB_8888);
                String model = copyModel();
                long init = System.nanoTime(); engine = openEngine(model);
                if (engine == 0) throw new IOException("没有可用的 Vulkan GPU，或模型初始化失败；见日志");
                double initMs = (System.nanoTime() - init) / 1e6;
                String gpu = gpuName(engine);
                for (int i=0; i<2 && !cancelled; i++) check(interpolate(engine, frames[0], frames[1], output));
                double[] times = new double[12]; JSONArray samples = new JSONArray();
                for (int i=0; i<times.length; i++) {
                    if (cancelled) return;
                    times[i] = interpolate(engine, frames[0], frames[1], output); check(times[i]); samples.put(times[i]);
                    final int count = i+1;
                    runOnUiThread(() -> status.setText("正在实测：" + count + "/12；不是120fps播放测试"));
                }
                JSONObject result = new JSONObject();
                result.put("schema", 1); result.put("device", Build.MANUFACTURER + " " + Build.MODEL);
                result.put("timestamp_unix_ms", System.currentTimeMillis());
                result.put("gpu", gpu); result.put("source", source); result.put("display_hz_at_start", displayHz);
                result.put("inference_including_bitmap_upload_download_ms", samples);
                result.put("model_init_ms", initMs); result.put("p95_ms", InferenceStats.p95(times));
                result.put("inference_only_budget_met", InferenceStats.meetsInferenceBudget(times));
                result.put("rendered_fps", JSONObject.NULL); result.put("av_offset_ms", JSONObject.NULL);
                result.put("live_added_latency_ms", JSONObject.NULL); result.put("sustained_20min_verified", false);
                result.put("playback_acceptance", "NOT_TESTED");
                result.put("total_probe_ms", (System.nanoTime()-started)/1e6);
                try (FileOutputStream f = openFileOutput("result.json", MODE_PRIVATE)) { f.write(result.toString(2).getBytes("UTF-8")); }
                try (FileOutputStream f = openFileOutput("generated.png", MODE_PRIVATE)) { output.compress(Bitmap.CompressFormat.PNG, 100, f); }
                String text = "GPU：" + gpu + "\n推理及位图传输 P95：" + String.format(java.util.Locale.ROOT, "%.2fms", InferenceStats.p95(times))
                    + "\n60个生成帧/秒的必要预算：16.67ms\n推理预算：" + (InferenceStats.meetsInferenceBudget(times) ? "通过；尚非播放验收" : "未通过；不进入正式集成")
                    + "\n源：" + source.getString("kind") + "\n实际呈现、音画同步、直播延迟、20分钟测试：未验证\n结果已保存 result.json，下面为生成的中间帧";
                final Bitmap shown = output; output = null;
                if (!cancelled) runOnUiThread(() -> { preview.setImageBitmap(shown); status.setText(text); });
                else shown.recycle();
                Log.i("RifeProbe", result.toString());
            } catch (Exception | LinkageError e) {
                Log.e("RifeProbe", "probe failed", e);
                if (!cancelled) runOnUiThread(() -> status.setText("测试失败：" + e.toString()));
            } finally {
                if (engine != 0) closeEngine(engine);
                if (frames != null) for (Bitmap b : frames) if (b != null) b.recycle();
                if (output != null) output.recycle();
                runOnUiThread(() -> {busy=false; synthetic.setEnabled(true); select.setEnabled(true);});
            }
        });
    }
    private static void check(double ms) throws IOException { if (!Double.isFinite(ms) || ms < 0) throw new IOException("RIFE处理失败"); }
    private String copyModel() throws IOException {
        File dir = new File(getFilesDir(), "rife-v4.6"); if (!dir.isDirectory() && !dir.mkdirs()) throw new IOException("模型目录创建失败");
        for (String name : new String[]{"flownet.param", "flownet.bin"}) {
            File target = new File(dir, name);
            try (InputStream in = getAssets().open("models/"+name); OutputStream out = new FileOutputStream(target)) {
                byte[] buffer = new byte[65536]; int n; while ((n=in.read(buffer)) != -1) out.write(buffer,0,n);
            }
        }
        return dir.getAbsolutePath();
    }
    private static Bitmap[] patterns() {
        Bitmap[] frames = new Bitmap[2];
        for (int i=0;i<2;i++) {
            frames[i]=Bitmap.createBitmap(1920,1080,Bitmap.Config.ARGB_8888);
            Canvas c=new Canvas(frames[i]); c.drawColor(0xff202030); Paint p=new Paint();
            for (int y=0;y<1080;y+=60) for(int x=0;x<1920;x+=60) {
                p.setColor(((x/60+y/60)%2==0)?0xffdddddd:0xff333344); c.drawRect(x,y,x+60,y+60,p);
            }
            p.setColor(0xffee4422); c.drawRect(300+i*16,300,560+i*16,560,p);
            p.setColor(0xffffffff); p.setTextSize(48); c.drawText("SYNTHETIC 1080P — NOT VIDEO",80,100,p);
        }
        return frames;
    }
    private Bitmap[] decodePair(Uri uri, JSONObject meta) throws Exception {
        MediaExtractor extractor=new MediaExtractor(); MediaCodec codec=null;
        Bitmap first=null, second=null;
        try {
            extractor.setDataSource(this,uri,null); MediaFormat format=null;
            for(int i=0;i<extractor.getTrackCount();i++) {
                MediaFormat f=extractor.getTrackFormat(i); String mime=f.getString(MediaFormat.KEY_MIME);
                if(mime!=null && mime.startsWith("video/")){format=f;extractor.selectTrack(i);break;}
            }
            if(format==null) throw new IOException("没有视频轨");
            int width=format.getInteger(MediaFormat.KEY_WIDTH), height=format.getInteger(MediaFormat.KEY_HEIGHT);
            if(width!=1920||height!=1080) throw new IOException("此探针要求1920×1080视频");
            meta.put("declared_fps",format.containsKey(MediaFormat.KEY_FRAME_RATE)?format.getInteger(MediaFormat.KEY_FRAME_RATE):JSONObject.NULL);
            format.setInteger(MediaFormat.KEY_COLOR_FORMAT, android.media.MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible);
            codec=MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME));
            meta.put("decoder",codec.getName()); codec.configure(format,null,null,0); codec.start();
            MediaCodec.BufferInfo info=new MediaCodec.BufferInfo(); boolean eos=false; long pts=-1;
            long deadline=System.nanoTime()+30_000_000_000L;
            while(second==null && !cancelled && System.nanoTime()<deadline) {
                if(!eos) {
                    int index=codec.dequeueInputBuffer(10000);
                    if(index>=0){ByteBuffer b=codec.getInputBuffer(index);int n=extractor.readSampleData(b,0);
                        if(n<0){codec.queueInputBuffer(index,0,0,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM);eos=true;}
                        else{codec.queueInputBuffer(index,0,n,extractor.getSampleTime(),0);extractor.advance();}}
                }
                int index=codec.dequeueOutputBuffer(info,10000);
                if(index>=0) {
                    try {
                        if(info.size>0 && (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG)==0) {
                            try(Image image=codec.getOutputImage(index)) {
                                if(image==null)throw new IOException("解码器未提供可读YUV图像");
                                Bitmap b=toBitmap(image);
                                if(first==null){first=b;pts=info.presentationTimeUs;}
                                else{second=b;meta.put("pair_delta_us",info.presentationTimeUs-pts);}
                            }
                        }
                    }finally{codec.releaseOutputBuffer(index,false);}
                    if((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM)!=0) break;
                }
            }
            if(second==null) throw new IOException("未获取到相邻两帧");
            long delta=meta.getLong("pair_delta_us");
            if(delta<16000||delta>17500) throw new IOException("相邻帧时间戳不符合60fps："+delta+"us");
            return new Bitmap[]{first,second};
        }catch(Exception e){if(first!=null)first.recycle();if(second!=null)second.recycle();throw e;}
        finally{if(codec!=null){try{codec.stop();}finally{codec.release();}}extractor.release();}
    }
    private static Bitmap toBitmap(Image image) {
        android.graphics.Rect crop=image.getCropRect(); int w=crop.width(),h=crop.height(); int[] pixels=new int[w*h];
        Image.Plane[] planes=image.getPlanes();
        ByteBuffer y=planes[0].getBuffer(),u=planes[1].getBuffer(),v=planes[2].getBuffer();
        int yp=y.position(),up=u.position(),vp=v.position();
        for(int row=0;row<h;row++) for(int col=0;col<w;col++) {
            int sx=col+crop.left, sy=row+crop.top;
            int yy=(y.get(yp+sy*planes[0].getRowStride()+sx*planes[0].getPixelStride())&255)-16;
            int uu=(u.get(up+(sy/2)*planes[1].getRowStride()+(sx/2)*planes[1].getPixelStride())&255)-128;
            int vv=(v.get(vp+(sy/2)*planes[2].getRowStride()+(sx/2)*planes[2].getPixelStride())&255)-128;
            // BT.601 limited-range preview only; not a production HDR/color pipeline.
            int r=clamp((298*yy+409*vv+128)>>8),g=clamp((298*yy-100*uu-208*vv+128)>>8),b=clamp((298*yy+516*uu+128)>>8);
            pixels[row*w+col]=0xff000000|(r<<16)|(g<<8)|b;
        }
        return Bitmap.createBitmap(pixels,w,h,Bitmap.Config.ARGB_8888);
    }
    private static int clamp(int x){return Math.max(0,Math.min(255,x));}
    @Override protected void onStop(){cancelled=true;super.onStop();}
    @Override protected void onDestroy(){cancelled=true;worker.shutdown();super.onDestroy();}
}
