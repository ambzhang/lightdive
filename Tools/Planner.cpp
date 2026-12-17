#include <llama.h>
#include <algorithm>
#include <string>
#include <vector>
#include <memory>
#include <cstring>
#include <mutex>
#include <atomic>
namespace {
std::atomic<bool> stopped(false);
std::mutex decode_lock;
struct Engine {
    llama_model *model=nullptr;
    llama_context *ctx=nullptr;
    std::vector<llama_token> last;
    Engine(const char* file) {
        llama_log_set([](ggml_log_level,const char*,void*){},nullptr);
        llama_backend_init();
        auto m=llama_model_default_params();
        m.load_mode=LLAMA_LOAD_MODE_MMAP;
        m.n_gpu_layers=0;
        model=llama_model_load_from_file(file,m);
        if (!model) return;
        auto p=llama_context_default_params();
        p.n_ctx=1024;
        p.n_batch=256;
        p.n_ubatch=128;
        p.n_threads=4;
        p.n_threads_batch=4;
        p.abort_callback=[](void*){return stopped.load();};
        ctx=llama_init_from_model(model,p);
    }
    ~Engine(){ if(ctx)llama_free(ctx); if(model)llama_model_free(model); }
    std::string run(const std::string& text) {
        if(!ctx || stopped)return {};
        auto vocab=llama_model_get_vocab(model);
        std::vector<llama_token> ids(text.size()+32);
        const int n=llama_tokenize(vocab,text.data(),int(text.size()),ids.data(),int(ids.size()),false,true);
        if(n<=0||n+90>int(llama_n_ctx(ctx)))return {};
        ids.resize(n);
        size_t shared=0;
        while(shared<last.size() && shared+1<ids.size() && ids[shared]==last[shared])++shared;
        auto mem=llama_get_memory(ctx);
        if(!shared || !llama_memory_seq_rm(mem,0,(llama_pos)shared,-1)) {
            llama_memory_clear(mem,false);shared=0;
        }
        last.clear();
        for(int i=int(shared);i<n;i+=128){
            if(stopped || llama_decode(ctx,llama_batch_get_one(ids.data()+i,std::min(n-i,128)))) return {};
        }
        auto sampler=std::unique_ptr<llama_sampler,decltype(&llama_sampler_free)>(llama_sampler_init_greedy(),llama_sampler_free);
        std::string answer;
        for(int i=0;i<88 && !stopped;++i){
            auto token=llama_sampler_sample(sampler.get(),ctx,-1);
            if(llama_vocab_is_eog(vocab,token)){last=std::move(ids);return answer;}
            char buffer[512];
            int count=llama_token_to_piece(vocab,token,buffer,sizeof buffer,0,false);
            if(count<0)return {};
            answer.append(buffer,count);
            if(llama_decode(ctx,llama_batch_get_one(&token,1)))return {};
        }
        return {};
    }
};
}
extern "C" void lc_cancel_plan(){ stopped=true; }
extern "C" int lc_plan(const char *file,const char *input,char *out,int capacity) {
    try {
        std::lock_guard<std::mutex> guard(decode_lock);
        stopped=false;
        static Engine engine(file);
        auto answer=engine.run(input);
        if(answer.empty()||int(answer.size())>=capacity)return 0;
        memcpy(out,answer.c_str(),answer.size()+1);
        return int(answer.size());
    } catch(...){return 0;}
}
#ifdef PROBE
#include <iostream>
#include <chrono>
int main(int argc,char** argv) {
    std::string system,request;
    std::getline(std::cin,system);
    while(std::getline(std::cin,request)) {
        std::string prompt="<|im_start|>system\n"+system+"<|im_end|>\n<|im_start|>user\n"+request+"<|im_end|>\n<|im_start|>assistant\n";
        char output[4096]={};
        auto begin=std::chrono::steady_clock::now();
        lc_plan(argv[1],prompt.c_str(),output,sizeof output);
        std::cout<<std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now()-begin).count()<<" ms "<<request<<" -> "<<output<<std::endl;
    }
}
#endif
