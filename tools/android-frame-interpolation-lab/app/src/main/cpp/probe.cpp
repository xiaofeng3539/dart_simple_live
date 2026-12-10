#include <jni.h>
#include <android/bitmap.h>
#include <chrono>
#include <fstream>
#include <memory>
#include <string>
#include <stdexcept>
#include <mutex>
#include "gpu.h"
#include "rife.h"

namespace {
std::mutex engineMutex;
struct GpuContext {
    std::unique_lock<std::mutex> lock;
    GpuContext():lock(engineMutex) { ncnn::create_gpu_instance(); }
    ~GpuContext() { ncnn::destroy_gpu_instance(); }
};
struct Engine {
    GpuContext context;
    std::unique_ptr<RIFE> rife;
    std::string gpu;
    Engine() {
        if (ncnn::get_gpu_count() == 0) throw std::runtime_error("Vulkan GPU unavailable");
        int index = ncnn::get_default_gpu_index();
        gpu = ncnn::get_gpu_info(index).device_name();
        rife.reset(new RIFE(index, false, false, false, 1, false, true));
    }
    ~Engine() { rife.reset(); }
};
struct Pixels {
    JNIEnv* env; jobject bitmap; AndroidBitmapInfo info{}; void* data=nullptr;
    Pixels(JNIEnv* e, jobject b):env(e),bitmap(b) {
        if (AndroidBitmap_getInfo(env,b,&info)!=0 || info.format!=ANDROID_BITMAP_FORMAT_RGBA_8888)
            throw std::runtime_error("Expected RGBA8888 bitmap");
        if (AndroidBitmap_lockPixels(env,b,&data)!=0) throw std::runtime_error("Bitmap lock failed");
    }
    ~Pixels(){if(data)AndroidBitmap_unlockPixels(env,bitmap);}
};
void fail(JNIEnv* env,const char* message){env->ThrowNew(env->FindClass("java/io/IOException"),message);}
}
extern "C" JNIEXPORT jlong JNICALL
Java_com_simplelive_interpolationlab_MainActivity_openEngine(JNIEnv* env,jclass,jstring path) {
    const char* chars=env->GetStringUTFChars(path,nullptr);
    if(!chars) return 0;
    std::string dir(chars); env->ReleaseStringUTFChars(path,chars);
    try {
        for(const char* name:{"flownet.param","flownet.bin"}) {
            std::ifstream f(dir+"/"+name,std::ios::binary|std::ios::ate);
            if(!f || f.tellg()<=0)throw std::runtime_error("Model file missing or empty");
        }
        std::unique_ptr<Engine> engine(new Engine());
        if(engine->rife->load(dir)!=0)throw std::runtime_error("Model load failed");
        return reinterpret_cast<jlong>(engine.release());
    }catch(const std::exception& e){fail(env,e.what());return 0;}
}
extern "C" JNIEXPORT jstring JNICALL
Java_com_simplelive_interpolationlab_MainActivity_gpuName(JNIEnv* env,jclass,jlong handle) {
    return env->NewStringUTF(reinterpret_cast<Engine*>(handle)->gpu.c_str());
}
extern "C" JNIEXPORT jdouble JNICALL
Java_com_simplelive_interpolationlab_MainActivity_interpolate(JNIEnv* env,jclass,jlong handle,jobject a,jobject b,jobject output) {
    try {
        auto start=std::chrono::steady_clock::now();
        Pixels pa(env,a),pb(env,b),po(env,output);
        int w=pa.info.width,h=pa.info.height;
        if(w!=1920||h!=1080||pb.info.width!=pa.info.width||pb.info.height!=pa.info.height||po.info.width!=pa.info.width||po.info.height!=pa.info.height)
            throw std::runtime_error("Probe requires matching 1920x1080 images");
        ncnn::Mat ma(w,h,(size_t)3,3),mb(w,h,(size_t)3,3),mo(w,h,(size_t)3,3);
        if(ma.empty()||mb.empty()||mo.empty())throw std::runtime_error("Image allocation failed");
        auto* da=static_cast<unsigned char*>(ma.data); auto* db=static_cast<unsigned char*>(mb.data);
        // Explicit CPU pack + Vulkan upload + GPU inference + download + unpack.
        // This baseline is not zero-copy and is intentionally timed as a whole.
        for(int y=0;y<h;y++)for(int x=0;x<w;x++)for(int c=0;c<3;c++) {
            da[(y*w+x)*3+c]=static_cast<unsigned char*>(pa.data)[y*pa.info.stride+x*4+c];
            db[(y*w+x)*3+c]=static_cast<unsigned char*>(pb.data)[y*pb.info.stride+x*4+c];
        }
        int rc=reinterpret_cast<Engine*>(handle)->rife->process(ma,mb,0.5f,mo);
        if(rc!=0)throw std::runtime_error("RIFE process failed");
        auto* src=static_cast<unsigned char*>(mo.data);
        for(int y=0;y<h;y++)for(int x=0;x<w;x++) {
            auto* dst=static_cast<unsigned char*>(po.data)+y*po.info.stride+x*4;
            for(int c=0;c<3;c++)dst[c]=src[(y*w+x)*3+c]; dst[3]=255;
        }
        return std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();
    }catch(const std::exception& e){fail(env,e.what());return -1;}
}
extern "C" JNIEXPORT void JNICALL
Java_com_simplelive_interpolationlab_MainActivity_closeEngine(JNIEnv*,jclass,jlong handle) {
    delete reinterpret_cast<Engine*>(handle);
}
