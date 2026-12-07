#!/usr/bin/env python3
"""Production assembly graphics tested through its terminal and pixel ABIs.

The C adapter only collects callbacks in the test process. All parsing, image
ownership, composition, checkpoint validation and file IO are production asm.
Python's standard-library codecs and an independent blend formula are oracles.
"""
from __future__ import annotations
import base64
import binascii
import ctypes as C
import os
from pathlib import Path
import random
import struct
import subprocess
import tempfile
import unittest
import zlib
from test_asm_image_filter import oracle_pixel, unpack

ROOT = Path(__file__).resolve().parents[1]
DEPS = ROOT / Path(os.environ.get("ZTTY_DEPS_DIR", ".asmr"))
ADAPTER = r'''
#include <stdint.h>
#include <stddef.h>
extern char **environ;
char **process_env;
unsigned char replies[65536]; size_t reply_len;
void setup(void){process_env=environ;}
void term_reply(const unsigned char*p,size_t n){
    while(n-- && reply_len<sizeof replies)replies[reply_len++]=*p++;
}
void term_present(void){}
'''

class Image(C.Structure):
    _fields_ = [('pixels', C.c_void_p), ('size', C.c_uint64)] + [
        (name, C.c_uint32) for name in ('id', 'number', 'width', 'height',
        'generation', 'scene', 'used', 'frames', 'first', 'current', 'state',
        'limit', 'remaining', 'anonymous')] + [('deadline', C.c_uint64)]
class Frame(C.Structure):
    _fields_ = [('pixels', C.c_void_p)] + [(n,C.c_uint32) for n in
        ('image','order','gap','used')] + [('reserved', C.c_uint64)]
PNAMES = ('used','image','id','scene','col','row','sx','sy','sw','sh','width',
          'height','columns','rows','x_offset','y_offset','z','flags','parent_image',
          'parent_placement','horizontal','vertical','scale_y','reserved')
class Placement(C.Structure):
    _fields_=[(n,C.c_int32 if n in ('col','row','z','horizontal','vertical') else C.c_uint32) for n in PNAMES]
class Scene(C.Structure):
    _fields_=[('pending',C.c_void_p),('length',C.c_uint64),('size',C.c_uint64),
              ('count',C.c_uint32),('sixels',C.c_uint32),('command',C.c_uint32*128)]
class Surface(C.Structure):
    _fields_=[('pixels',C.c_void_p)]+[(n,C.c_uint32)for n in ('width','height','stride','cw','ch','px','py')]

def png_rgba(w,h,pixels):
    def chunk(k,d):return struct.pack('>I',len(d))+k+d+struct.pack('>I',binascii.crc32(k+d)&0xffffffff)
    rows=b''.join(b'\0'+pixels[y*w*4:(y+1)*w*4]for y in range(h))
    return b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',w,h,8,6,0,0,0))+chunk(b'IDAT',zlib.compress(rows))+chunk(b'IEND',b'')

def blend(dst,src):
    if src[3]==255:return src
    if not src[3]:return dst
    alpha=src[3]*255+dst[3]*(255-src[3])
    return bytes((src[c]*src[3]*255+dst[c]*dst[3]*(255-src[3])+alpha//2)//alpha for c in range(3))+bytes([(alpha+127)//255])

class Graphics(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder=tempfile.TemporaryDirectory(prefix='ztty-graphics-')
        folder=Path(cls.folder.name);(folder/'adapter.c').write_text(ADAPTER)
        names=('common','terminal','text_protocol','grapheme','reflow','checkpoint')
        sources=[ROOT/"src"/(n+'.s')for n in names]+sorted((ROOT/"src").glob('graphics*.s'))
        subprocess.run(['cc','-shared','-fPIC','-Wl,-Bsymbolic','-Wl,-z,notext',
            '-Wa,-I'+str(ROOT / "include"),*map(str,sources),str(DEPS/"lib/libimagecodecs.a"),str(folder/'adapter.c'),
            '-o',str(folder/'graphics.so')],check=True,capture_output=True)
        cls.l=C.CDLL(str(folder/'graphics.so'));cls.l.setup()
        cls.l.term_feed.argtypes=[C.c_void_p,C.c_size_t]
        cls.l.term_row.argtypes=[C.c_uint];cls.l.term_row.restype=C.c_void_p
        cls.l.term_cell_utf8.argtypes=[C.c_void_p,C.c_void_p,C.c_size_t]
        cls.l.graphics_tick.argtypes=[C.c_uint64];cls.l.graphics_tick.restype=C.c_uint64
        cls.l.graphics_frame_write.argtypes=[C.c_int,C.c_uint64]
        cls.images=(Image*256).in_dll(cls.l,'gfx_images')
        cls.frames=(Frame*1024).in_dll(cls.l,'gfx_frames')
        cls.placements=(Placement*1024).in_dll(cls.l,'gfx_placements')
        cls.scenes=(Scene*2).in_dll(cls.l,'gfx_scenes')
        assert C.sizeof(Image)==80 and C.sizeof(Placement)==96 and C.sizeof(Frame)==32
    @classmethod
    def tearDownClass(cls):cls.folder.cleanup()
    def setUp(self):
        self.l.term_graphics_event(1,1,0,0)
        self.assertEqual(self.l.term_init(20,8),0)
        self.l.term_set_cell_metrics(8,16)
        self.u64('reply_len').value=0
        self.u32('gfx_next_id').value=1
    def u32(self,n):return C.c_uint32.in_dll(self.l,n)
    def u64(self,n):return C.c_uint64.in_dll(self.l,n)
    def feed(self,b,chunk=None):
        for at in range(0,len(b),chunk or max(1,len(b))):self.l.term_feed(b[at:at+(chunk or len(b))],min(chunk or len(b),len(b)-at))
    @staticmethod
    def wire(h,p=b'',encoded=False):return b'\x1b_G'+h.encode()+b';'+(p if encoded else base64.b64encode(p))+b'\x1b\\'
    def apc(self,h,p=b'',chunk=None,encoded=False):self.feed(self.wire(h,p,encoded),chunk)
    def image(self,id,scene=0):
        found=[i for i in self.images if i.used and i.id==id and i.scene==scene]
        self.assertEqual(len(found),1,(id,scene,len(found)))
        return found[0]
    def pixels(self,id,scene=0):
        i=self.image(id,scene);return C.string_at(i.pixels,i.size)
    def placed(self,id=None):
        return [p for p in self.placements if p.used and(id is None or self.images[p.image].id==id)]
    def replies(self):return bytes((C.c_ubyte*65536).in_dll(self.l,'replies'))[:self.u64('reply_len').value]
    def checkpoint(self,kind='graphics',known=0):
        fd=os.memfd_create('ztty-test-checkpoint')
        try:
            fn={'graphics':self.l.graphics_checkpoint_write,'frame':self.l.graphics_frame_write,'terminal':self.l.term_checkpoint_export}[kind]
            result=fn(fd,known)if kind=='frame'else fn(fd)
            self.assertEqual(result,0)
            os.lseek(fd,0,0);chunks=[]
            while b:=os.read(fd,1048576):chunks.append(b)
            return b''.join(chunks)
        finally:os.close(fd)
    def restore(self,data,kind='graphics'):
        fd=os.memfd_create('ztty-test-restore')
        try:
            at=0
            while at<len(data):at+=os.write(fd,data[at:])
            os.lseek(fd,0,0)
            return {'graphics':self.l.graphics_checkpoint_read,'frame':self.l.graphics_frame_read,'terminal':self.l.term_checkpoint_import}[kind](fd)
        finally:os.close(fd)
    def state(self):
        image_states=[]
        for index,i in enumerate(self.images):
            if not i.used:continue
            fs=[(f.order,f.gap,C.string_at(f.pixels,i.size))for f in self.frames if f.used and f.image==index]
            image_states.append((i.id,i.number,i.width,i.height,i.scene,i.frames,i.current,
                i.state,i.limit,i.remaining,i.anonymous,C.string_at(i.pixels,i.size),sorted(fs)))
        placements=[tuple(getattr(p,n)for n in PNAMES)for p in self.placed()]
        return image_states,placements
    def canvas(self,layer=0,bg=0xff0000ff):
        w=self.u32('term_cols').value*8;h=self.u32('term_rows').value*16
        pixels=(C.c_uint32*(w*h))(*([bg]*(w*h)))
        surface=Surface(C.addressof(pixels),w,h,w*4,8,16,0,0)
        self.l.gfx_paint(C.byref(surface),layer)
        return w,h,list(pixels)
    def test_raw_png_compression_and_every_read_boundary(self):
        rgba=bytes([250,12,90,255,3,240,9,127,8,9,222,0,77,88,99,255])
        variants=[('f=32,s=2,v=2',rgba),('f=100',png_rgba(2,2,rgba)),
                  ('f=32,s=2,v=2,o=z',zlib.compress(rgba)),('f=100,o=z',zlib.compress(png_rgba(2,2,rgba)))]
        for index,(fields,data)in enumerate(variants,1):
            self.apc(f'a=T,i={index},C=1,'+fields,data,chunk=1)
            self.assertEqual(self.pixels(index),rgba)
        rgb=bytes([r for n,r in enumerate(rgba)if n%4!=3]);self.apc('a=t,i=8,f=24,s=2,v=2',rgb)
        self.assertEqual(self.pixels(8),b''.join(rgb[n:n+3]+b'\xff'for n in range(0,len(rgb),3)))
    def test_chunks_unpadded_final_large_apc_and_text_between(self):
        rng=random.Random(73);data=rng.randbytes(128*128*4)
        self.apc('a=t,i=1,s=128,v=128,m=1',data[:12000]);self.feed(b'between')
        self.apc('a=t,m=1',data[12000:24000]);self.apc('m=0',base64.b64encode(data[24000:]).rstrip(b'='),encoded=True)
        self.assertEqual(self.pixels(1),data)
        self.apc('a=t,i=2,s=128,v=128',data,chunk=997);self.assertEqual(self.pixels(2),data)
        self.apc('a=t,i=3,s=1,v=1,m=1');self.apc('m=0',b'abcd');self.assertEqual(self.pixels(3),b'abcd')
    def test_failed_replacement_preserves_existing_image_and_placement(self):
        self.apc('a=T,i=9,p=7,C=1,s=1,v=1',b'\xff\0\0\xff');before=self.state()
        for header,data in [('a=T,i=9,s=1,v=1,x=1',b'abcd'),('a=T,i=9,s=1,v=1,c=65536',b'abcd'),
                            ('a=T,i=9,f=100',b'not png'),('a=T,i=9,s=1,v=1',b'abc'),
                            ('a=T,i=9,s=1,v=1,o=z',b'bad zlib')]:
            self.apc(header,data);self.assertEqual(self.state(),before)
        self.assertIn(b'EINVAL',self.replies())
    def test_query_quiet_identity_and_unknown_fields(self):
        self.apc('a=q,i=5,s=1,v=1',b'abcd');self.assertFalse(any(i.used for i in self.images))
        self.apc('a=t,i=6,I=3,s=1,v=1',b'abcd');self.assertIn(b'EINVAL',self.replies())
        self.apc('a=t,i=7,k=3,s=1,v=1',b'abcd');self.assertIn(b'ENOTSUP',self.replies())
        self.u64('reply_len').value=0
        self.apc('a=t,i=1,q=1,s=1,v=1',b'abcd');self.apc('a=t,i=2,q=2,s=1,v=1',b'bad')
        self.assertEqual(self.replies(),b'')
        self.apc('a=q,e=T,i=88,f=24,t=f,o=z,c=2,U=1,P=3,H=-2,k=3')
        reply=self.replies();self.assertIn(b'e=T',reply);self.assertIn(b't=f',reply);self.assertNotIn(b'k=3',reply)
    def test_cancellation_and_feature_query_preserve_correct_transfer(self):
        self.apc('a=t,i=4,s=1,v=1,m=1',b'abc');self.apc('a=q,e=p,i=8,U=1')
        self.apc('m=0',b'd');self.assertEqual(self.pixels(4),b'abcd')
        self.feed(b'\x1b_Ga=t,i=5,s=1,v=1;YQ\x18ok');self.apc('a=t,i=6,s=1,v=1',b'abcd')
        self.assertFalse(any(i.used and i.id==5 for i in self.images));self.assertEqual(self.pixels(6),b'abcd')
        for bad in (b'A',b'AB==',b'A===',b'YWJj=',b'YW=Jj',b'YWJj$'):
            self.apc('a=t,i=7,s=1,v=1',bad,encoded=True)
        self.assertFalse(any(i.used and i.id==7 for i in self.images))
    def test_geometry_layers_alpha_and_viewport_clipping(self):
        self.apc('a=T,i=1,C=1,s=2,v=1,c=2,r=1',b'\xff\0\0\xff\0\xff\0\x80')
        w,h,p=self.canvas()
        for x in range(16):
            expected=oracle_pixel([(255,0,0,255),(0,255,0,128)],2,(0,0,2,1),(16,8),(x,0),0xff0000ff)
            self.assertLessEqual(max(abs(a-b) for a,b in zip(unpack(p[4*w+x]),unpack(expected))),2)
        self.assertEqual(p[3*w],0xff0000ff)
        self.apc('a=T,i=2,C=1,s=1,v=1,z=-1',b'\0\0\xff\xff')
        self.apc('a=T,i=3,C=1,s=1,v=1,z=-1073741825',b'\xff\xff\0\xff')
        self.assertEqual(self.canvas(-1)[2][0],0xff0000ff);self.assertEqual(self.canvas(-2)[2][0],0xffffff00)
        self.apc('a=p,i=1,p=2,c=65535,r=65535,X=7,Y=15,C=1')
        self.assertEqual(len(self.canvas()[2]),20*8*8*16)
    def test_translucent_surface_uses_premultiplied_source_over(self):
        rng=random.Random(428)
        for _ in range(40):
            source=rng.randbytes(4);alpha=rng.randrange(256)
            dest=[rng.randrange(alpha+1)for _ in range(3)]
            packed=(alpha<<24)|(dest[0]<<16)|(dest[1]<<8)|dest[2]
            self.apc('a=T,i=41,C=1,s=1,v=1',source)
            pixel=self.canvas(bg=packed)[2][0]
            expected=[(source[c]*source[3]+dest[c]*(255-source[3])+127)//255 for c in range(3)]
            out_alpha=source[3]+(alpha*(255-source[3])+127)//255
            self.assertEqual(pixel,(out_alpha<<24)|(expected[0]<<16)|(expected[1]<<8)|expected[2])
    def test_cursor_and_placement_replacement(self):
        self.apc('a=T,i=1,p=2,s=16,v=16',bytes([1,2,3,255])*256)
        self.assertEqual((self.u32('term_cursor_x').value,self.u32('term_cursor_y').value),(2,1))
        self.apc('a=p,i=1,p=2,c=1,r=1,C=1');self.assertEqual(len(self.placed(1)),1)
        self.apc('a=p,i=1,p=0,C=1');self.apc('a=p,i=1,p=0,C=1');self.assertEqual(len(self.placed(1)),3)
    def test_image_numbers_keep_transmission_order_when_old_image_animates(self):
        self.apc('a=T,I=7,C=1,s=1,v=1',b'aaaa');older=self.placed()[0].image;oldid=self.images[older].id
        self.apc('a=t,I=7,s=1,v=1',b'bbbb');newer=max(i.id for i in self.images if i.used)
        self.apc(f'a=f,i={oldid},s=1,v=1',b'cccc');self.apc(f'a=a,i={oldid},c=2')
        self.apc('a=p,I=7,p=77,C=1');p=[p for p in self.placed()if p.id==77][0]
        self.assertEqual(self.images[p.image].id,newer)
    def test_delete_selectors_and_unreferenced_storage(self):
        for selector in ('a','i','n','c','p','q','r','x','y','z'):
            self.setUp();self.apc('a=T,I=55,p=7,C=1,s=1,v=1,z=2',b'abcd');id=self.placed()[0].image;id=self.images[id].id
            options={'a':'','i':f',i={id}','n':',I=55','c':'','p':',x=1,y=1','q':',x=1,y=1,z=2',
                     'r':f',x={id},y={id}','x':',x=1','y':',y=1','z':',z=2'}[selector]
            self.apc('a=d,d='+selector+options);self.assertEqual(self.placed(),[],selector)
            self.assertTrue(any(i.used for i in self.images),selector)
            self.apc(f'a=d,d=I,i={id}');self.assertFalse(any(i.used for i in self.images))
    def test_relative_anchors_cycles_depth_and_parent_delete(self):
        for i in range(1,20):self.apc(f'a=t,i={i},s=1,v=1',bytes([i,0,0,255]))
        self.apc('a=p,i=1,p=1,C=1')
        for i in range(2,18):self.apc(f'a=p,i={i},p=1,P={i-1},Q=1,H=1,C=1')
        self.assertEqual(len(self.placed()),17)
        self.apc('a=p,i=18,p=1,P=17,Q=1,C=1');self.assertEqual(len(self.placed()),17)
        self.apc('a=p,i=1,p=1,P=2,Q=1,C=1');self.assertEqual(self.placed(1)[0].parent_image,0)
        self.apc('a=p,i=19,p=1,C=1');self.apc('a=p,i=1,p=1,P=19,Q=1,C=1')
        self.assertEqual(self.placed(1)[0].parent_image,0)
        self.apc('a=d,d=I,i=1');self.assertEqual([self.images[p.image].id for p in self.placed()],[19])
    def test_placeholder_raw_ids_inheritance_and_tile_paint(self):
        image_id=(2<<24)|42
        self.apc(f'a=T,i={image_id},p=7,U=1,c=2,r=1,C=1,s=2,v=1',b'\xff\0\0\xff\0\xff\0\xff')
        text='\x1b[38;5;42m\x1b[58;5;7m'+chr(0x10eeee)+chr(0x305)+chr(0x305)+chr(0x30e)+chr(0x10eeee)
        self.feed(text.encode(),chunk=1);self.l.gfx_placeholder_refresh()
        self.assertEqual(self.u32('gfx_placeholder_count').value,1)
        run=list((C.c_uint32*8).in_dll(self.l,'gfx_placeholder_runs'))
        self.assertEqual(run[:7],[image_id,7,0,0,0,0,2])
        w,h,p=self.canvas();self.assertEqual(p[4*w],0xffff0000);self.assertEqual(p[4*w+15],0xff00ff00)
        self.feed(b'\rX');self.l.gfx_placeholder_refresh();self.assertEqual(self.u32('gfx_placeholder_count').value,1)
        self.assertEqual(list((C.c_uint32*8).in_dll(self.l,'gfx_placeholder_runs'))[:7],[42,7,1,0,0,0,1])
    def test_animation_blending_frames_composition_and_delete(self):
        rng=random.Random(78)
        for iteration in range(30):
            self.setUp();base=rng.randbytes(16);patch=rng.randbytes(8)
            self.apc('a=t,i=1,s=2,v=2',base)
            self.apc('a=f,i=1,s=1,v=2,x=1,c=1,z=17',patch)
            expected=base[:4]+blend(base[4:8],patch[:4])+base[8:12]+blend(base[12:16],patch[4:])
            self.apc('a=a,i=1,c=2');self.assertEqual(self.pixels(1),expected,iteration)
            self.apc('a=c,i=1,c=2,r=1,x=0,y=0,X=1,Y=1,w=1,h=1,C=1')
            self.assertEqual(self.pixels(1),base[12:16]+expected[4:])
            before=self.state();self.apc('a=c,i=1,c=2,r=2,x=0,y=0,X=0,Y=0,w=1,h=1');self.assertEqual(self.state(),before)
            self.apc('a=d,i=1,d=f,r=1');self.assertEqual(self.image(1).frames,1)
            self.apc('a=d,i=1,d=F');self.assertFalse(any(i.used for i in self.images))
    def test_animation_clock_loading_loops_gapless_and_hidden(self):
        self.apc('a=T,i=1,s=1,v=1,C=1',b'aaaa');self.apc('a=f,i=1,s=1,v=1,z=20',b'bbbb')
        self.apc('a=a,i=1,r=1,z=10');i=self.image(1);i.state=3;i.current=0;i.deadline=0
        self.assertEqual(self.l.graphics_tick(1000),1010);self.assertEqual(self.l.graphics_tick(1010),1030);self.assertEqual(i.current,1)
        self.l.graphics_tick(1030);self.assertEqual(i.current,0)
        i.state=2;i.current=1;i.deadline=0;i.first=0;self.l.graphics_tick(2000);self.assertEqual(self.l.graphics_tick(2020),0);self.assertEqual(i.first,1)
        self.apc('a=f,i=1,s=1,v=1,z=30',b'cccc');self.assertEqual(i.current,2);self.assertEqual(i.first,0)
        i.state=3;i.limit=1;i.remaining=1;i.current=2;i.deadline=0;self.l.graphics_tick(3000);self.l.graphics_tick(3030);self.assertEqual(i.state,1)
        for f in self.frames:
            if f.used:f.gap=0
        i.state=3;i.deadline=0;self.assertEqual(self.l.graphics_tick(4000),0)
        self.apc('a=d,d=a');self.assertEqual(self.l.graphics_tick(5000),0)
    def test_sixel_modes_pixel_erasure_and_history(self):
        sixel=b'\x1bP0;1q"1;1;16;16#1;2;100;0;0!16~-!16~-!16N\x1b\\'
        self.feed(sixel,chunk=1);image=[i for i in self.images if i.used][0];id=image.id
        self.assertEqual((image.width,image.height),(16,16));self.assertEqual(self.u32('term_cursor_y').value,1)
        self.feed(b'\x1b[1;1HX');pixels=self.pixels(id)
        self.assertTrue(all(pixels[(y*16+x)*4+3]==0 for y in range(16)for x in range(8)))
        self.assertTrue(all(pixels[(y*16+x)*4+3]==255 for y in range(16)for x in range(8,16)))
        self.feed(b'X');self.assertFalse(any(i.used for i in self.images))
        self.feed(b'\x1b[?80h\x1b[3;5H'+sixel)
        self.assertEqual((self.u32('term_cursor_x').value,self.u32('term_cursor_y').value),(4,2))
        p=self.placed()[0];self.assertEqual((p.col,p.row),(0,0))
        self.feed(b'\x1b[?80l\x1b[?8452h'+sixel)
        self.assertEqual(self.u32('term_cursor_x').value,6)
    def test_primary_alternate_history_and_reflow(self):
        self.apc('a=T,i=1,C=1,s=1,v=1',b'abc\xff');self.feed(b'\x1b[?1049h')
        self.apc('a=T,i=1,C=1,s=1,v=1',b'efg\xff');self.assertEqual(self.pixels(1,0),b'abc\xff');self.assertEqual(self.pixels(1,1),b'efg\xff')
        self.feed(b'\x1b[?1049l');self.assertEqual(self.pixels(1),b'abc\xff')
        self.feed(b'\x1b[8;1H\n');p=self.placed(1)[0];self.assertEqual(p.row,-1)
        self.l.term_scroll_view(1);self.assertEqual(self.canvas()[2][0],0xff616263)
        self.l.term_resize(10,8);self.assertTrue(any(p.used for p in self.placements))
    def test_external_transports_offsets_cleanup_and_sensitive_paths(self):
        with tempfile.TemporaryDirectory(prefix='ztty-gfx-')as tmp:
            d=Path(tmp);file=d/'image';file.write_bytes(b'prefix'+b'abcd'+b'tail')
            self.apc('a=t,i=1,t=f,s=1,v=1,O=6,S=4',os.fsencode(file));self.assertEqual(self.pixels(1),b'abcd')
            link=d/'link';link.symlink_to(file);self.apc('a=t,i=2,t=f,s=1,v=1,O=6,S=4',os.fsencode(link));self.assertEqual(self.pixels(2),b'abcd')
            temp=d/'tty-graphics-protocol-owned';temp.write_bytes(b'efgh');self.apc('a=t,i=3,t=t,s=1,v=1',os.fsencode(temp));self.assertFalse(temp.exists())
            keep=d/'unrelated';keep.write_bytes(b'ijkl');self.apc('a=t,i=4,t=t,s=1,v=1',os.fsencode(keep));self.assertTrue(keep.exists())
            fifo=d/'fifo';os.mkfifo(fifo)
            for path in ('/proc/self/status','/sys/kernel/uevent_seqnum','/dev/zero',str(fifo),'relative'):
                self.apc('a=t,i=9,t=f,s=1,v=1,S=4',os.fsencode(path))
                self.assertFalse(any(i.used and i.id==9 for i in self.images))
            if Path('/dev/shm').is_dir():
                name='ztty-gfx-'+os.urandom(10).hex();shared=Path('/dev/shm')/name
                try:
                    shared.write_bytes(b'mnop');self.apc('a=t,i=5,t=s,s=1,v=1',name.encode());self.assertEqual(self.pixels(5),b'mnop');self.assertFalse(shared.exists())
                finally:shared.unlink(missing_ok=True)
    def test_scene_byte_and_frame_limits_preserve_existing_content(self):
        pixel=b'\x12\x34\x56\xff';compressed=zlib.compress(pixel*(1024*2048))
        for id in range(1,5):self.apc(f'a=t,i={id},s=1024,v=2048,o=z',compressed)
        self.assertEqual(self.scenes[0].size,32*1024*1024)
        self.apc('a=t,i=5,s=1,v=1',pixel);self.assertFalse(any(i.used and i.id==5 for i in self.images))
        self.apc('a=t,i=1,s=1,v=1',pixel);self.assertEqual(self.image(1).size,4)
        self.assertEqual(self.scenes[0].size,24*1024*1024+4)
        self.setUp();self.apc('a=t,i=1,s=1,v=1',pixel)
        for _ in range(511):self.apc('a=f,i=1,s=1,v=1',pixel)
        self.assertEqual(self.image(1).frames,512);self.apc('a=f,i=1,s=1,v=1',pixel);self.assertEqual(self.image(1).frames,512)
    def test_checkpoint_roundtrip_and_every_truncated_prefix_is_atomic(self):
        self.apc('a=T,i=1,p=1,C=1,s=2,v=1',b'abcdwxyz');self.apc('a=f,i=1,s=1,v=1,c=1',b'1234')
        self.apc('a=t,i=2,s=1,v=1,m=1',b'abc');saved=self.checkpoint();expected=self.state()
        self.apc('a=d,d=I,i=1');self.assertEqual(self.restore(saved),0);self.assertEqual(self.state(),expected)
        for cut in range(len(saved)):
            self.assertLess(self.restore(saved[:cut]),0,cut);self.assertEqual(self.state(),expected,cut)
        self.apc('m=0',b'd');self.assertEqual(self.pixels(2),b'abcd')
    def test_empty_import_releases_animated_scenes_and_slots_can_be_reused(self):
        for kind in ('graphics', 'frame', 'terminal'):
            with self.subTest(kind=kind):
                self.setUp()
                empty = self.checkpoint(kind)
                self.apc('a=T,i=1,p=1,C=1,s=2,v=1', b'abcdwxyz')
                self.apc('a=f,i=1,s=1,v=1,c=1', b'1234')
                self.apc('a=t,i=2,s=1,v=1,m=1', b'abc')
                saved, expected = self.checkpoint(kind), self.state()
                self.assertEqual(self.restore(empty, kind), 0)
                self.assertEqual(self.state(), ([], []))
                self.assertFalse(any(frame.used for frame in self.frames))
                self.assertTrue(all(not scene.count and not scene.pending for scene in self.scenes))
                self.assertEqual(self.restore(empty, kind), 0)
                self.apc('a=T,i=9,p=4,C=1,s=1,v=1', b'\x11\x22\x33\xff')
                self.assertEqual(self.pixels(9), b'\x11\x22\x33\xff')
                self.assertEqual(self.restore(saved, kind), 0)
                self.assertEqual(self.state(), expected)

    def test_full_terminal_checkpoint_preserves_arbitrary_image_boundaries(self):
        payload=b'\x1b[38;2;1;2;3m'+self.wire('a=T,i=7,C=1,s=2,v=1',b'abcdefgh')+'中文👩\u200d🔬'.encode()
        for at in range(len(payload)+1):
            self.setUp();self.feed(payload[:at]);saved=self.checkpoint('terminal');self.feed(payload[at:]);expected=self.state()
            self.assertEqual(self.restore(saved,'terminal'),0,at);self.feed(payload[at:]);self.assertEqual(self.state(),expected,at)
        large=self.wire('a=t,i=8,s=64,v=64',bytes([1,2,3,255])*4096)
        for at in (4095,4096,8191,16384,len(large)-1):
            self.setUp();self.feed(large[:at]);saved=self.checkpoint('terminal');self.assertEqual(self.restore(saved,'terminal'),0);self.feed(large[at:]);self.assertEqual(self.image(8).size,16384)
    def test_incremental_frames_reuse_pixel_ownership_and_reject_bad_metadata(self):
        self.apc('a=T,i=1,C=1,s=128,v=128',b'abcd'*(128*128));full=self.checkpoint('frame',0)
        self.assertEqual(self.restore(full,'frame'),0);rev=self.u64('gfx_revision').value
        unchanged=self.checkpoint('frame',rev);self.assertEqual(len(unchanged),24)
        self.assertEqual(self.restore(unchanged,'frame'),0)
        self.apc('a=p,i=1,p=2,C=1,c=3');pointer=self.image(1).pixels;delta=self.checkpoint('frame',rev)
        self.assertLess(len(delta),1024);self.assertEqual(self.restore(delta,'frame'),0);self.assertEqual(self.image(1).pixels,pointer)
        before=self.state();bad=bytearray(delta);bad[-1]=1
        self.assertLess(self.restore(bad,'frame'),0);self.assertEqual(self.state(),before)
        for cut in (0,8,23,24,100,len(delta)-1):
            self.assertLess(self.restore(delta[:cut],'frame'),0);self.assertEqual(self.image(1).pixels,pointer)
        self.apc('a=d,d=I,i=1');self.assertLess(self.restore(delta,'frame'),0)
        self.assertEqual(self.restore(full,'frame'),0);self.assertEqual(self.pixels(1),b'abcd'*(128*128))

if __name__=='__main__':unittest.main(verbosity=2)
