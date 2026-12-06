/* Test-only native ABI fixture. Fault modes deliberately violate cooperative
 * cleanup. Do not install or load this library outside isolated tests. */
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <dirent.h>
#include <ctype.h>

typedef struct { const unsigned char *input; uint64_t len; unsigned char *output; uint64_t cap; } Args;
typedef struct { const char *signature; uint64_t len; int (*call)(void *,const Args *,uint64_t *); } Method;
typedef struct { uint32_t size,version; const char *id; uint64_t len; uint32_t count,pad; const Method *methods; int (*create)(void **); int (*destroy)(void *); } Interface;
typedef struct { uint64_t magic; uint16_t abi,reserved; uint32_t size,major,minor,patch,flags,count,pad; const Interface *const *list; int (*unload)(void); } Descriptor;
_Static_assert(sizeof(Args)==32 && sizeof(Method)==24 && sizeof(Interface)==56 && sizeof(Descriptor)==56,"ABI");
#ifndef VERSION
#define VERSION 1
#endif
#ifndef FLAGS
#define FLAGS 1
#endif
static int instance;
static void marker(const char *label,int pid) {
    const char *path=getenv("ZTTY_PLUGIN_TEST_MARKER");
    if (!path) return;
    FILE *f=fopen(path,"a");
    if (!f) abort();
    if(pid>=0) fprintf(f,"%s %d\n",label,pid); else fprintf(f,"%s\n",label);
    fclose(f);
}
static int create(void **p) { *p=&instance;marker("create",getpid());return 0; }
static int destroy(void *p) { (void)p;marker("destroy",-1);return 0; }
static int unload(void) { return 0; }
static int transform(void *p,const Args *a,uint64_t *count) {
    (void)p;
    marker("transform",-1);
    const unsigned char *s=a->input;
    size_t n=a->len;
#ifdef EXAMPLE
    size_t indent=SIZE_MAX;
    for(size_t i=0;i<n;){
        size_t end=i;while(end<n && s[end]!='\n')end++;
        size_t k=i;while(k<end && s[k]==' ')k++;
        size_t j=k;while(j<end && isspace(s[j]))j++;
        if(j<end && k-i<indent)indent=k-i;
        i=end+(end<n);
    }
    if(indent==SIZE_MAX)indent=0;
    if(n>a->cap)return -2;
    size_t out=0;
    for(size_t i=0;i<n;){
        size_t end=i;while(end<n && s[end]!='\n')end++;
        end+=(end<n);
        size_t k=i;while(k<end && k-i<indent && s[k]==' ')k++;
        memcpy(a->output+out,s+k,end-k);out+=end-k;i=end;
    }
    *count=out;return 0;
#else
    size_t trim=n;while(trim && isspace(s[trim-1]))trim--;
#define IS(x) (trim==sizeof(x)-1 && !memcmp(s,x,sizeof(x)-1))
    if(IS("invalid-count")){*count=UINT64_MAX;return 0;}
    if(IS("invalid-utf8")){a->output[0]=255;*count=1;return 0;}
    if(IS("panic"))return -5; /* ABI status, not a language unwind. */
    if(IS("crash"))abort();
    if(IS("timeout"))sleep(30);
    if(IS("cpu"))for(;;)__asm__ volatile("" ::: "memory");
    if(IS("closed-channel-child") || IS("child-timeout") || IS("leaked-channel")){
        int closed=IS("closed-channel-child"), delay=IS("child-timeout");
        pid_t child=fork();if(child<0)abort();
        if(!child){
            if(closed){int fd=open("/dev/null",O_RDWR);if(fd<0)_exit(1);for(int i=0;i<3;i++)dup2(fd,i);if(fd>2)close(fd);}
            execl("/bin/sleep","sleep","30",(char*)0);_exit(1);
        }
        marker("child",child);if(delay)sleep(30);
        s=(const unsigned char*)"child";n=5;
    }else if(IS("stdout-junk")){
        static const char junk[]="not-a-protocol-header";
        if(write(1,junk,sizeof(junk)-1)<0)abort();
        s=(const unsigned char*)"junk";n=4;
    }else if(IS("empty")){n=0;}
    else if(IS("limits")){
        DIR *d=opendir("/proc/self/fd");if(!d)abort();
        unsigned fds=0;struct dirent *e;
        while((e=readdir(d)))if(strcmp(e->d_name,".")&&strcmp(e->d_name,".."))fds++;
        closedir(d);
        int k=snprintf((char*)a->output,a->cap,"fds=%u\n",fds);
        FILE *f=fopen("/proc/self/limits","r");if(!f||k<0||(uint64_t)k>=a->cap)abort();
        size_t got=fread(a->output+k,1,a->cap-k,f);fclose(f);*count=k+got;return 0;
    }
#undef IS
    if(n>a->cap)return -2;
    memcpy(a->output,s,n);*count=n;return 0;
#endif
}
static const char signature[]="v1:transform:mut(utf8,bytes_mut)->result<u64>";
static const char id[]="dev.project-z.ztty.text";
static const Method method={signature,sizeof(signature)-1,transform};
static const Interface interface={sizeof(Interface),VERSION,id,sizeof(id)-1,1,0,&method,create,destroy};
static const Interface *const interfaces[]={&interface};
static const Descriptor descriptor={UINT64_C(0x315f4e4947554c50),1,0,sizeof(Descriptor),1,0,0,FLAGS,1,0,interfaces,unload};
const Descriptor *zplugin_entry_v1(void){return &descriptor;}
