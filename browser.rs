#![no_std]
#![no_main]
#![allow(non_snake_case, static_mut_refs)]
use core::{mem, ptr};
type H = usize;
type W = *const u16;
#[repr(C)] #[derive(Default,Copy,Clone)]
struct Rect { left:i32, top:i32, right:i32, bottom:i32 }
#[repr(C)]
struct Class { style:u32, proc:usize, cls_extra:i32, wnd_extra:i32, instance:H, icon:H, cursor:H, brush:H, menu:W, name:W }
#[link(name="user32",kind="raw-dylib")]
extern "system" {
 fn RegisterClassW(c:*const Class)->u16;
 fn CreateWindowExW(ex:u32,c:W,t:W,s:u32,x:i32,y:i32,w:i32,h:i32,parent:H,id:H,inst:H,p:H)->H;
 fn DefWindowProcW(w:H,m:u32,a:H,b:isize)->isize;
 fn GetMessageW(msg:*mut usize,w:H,min:u32,max:u32)->i32;
 fn TranslateMessage(msg:*const usize)->i32; fn DispatchMessageW(msg:*const usize)->isize;
 fn PostQuitMessage(n:i32); fn GetClientRect(w:H,r:*mut Rect)->i32;
 fn MoveWindow(w:H,x:i32,y:i32,width:i32,height:i32,repaint:i32)->i32;
 fn ShowWindow(w:H,n:i32)->i32; fn SetWindowTextW(w:H,s:W)->i32;
 fn GetWindowTextW(w:H,s:*mut u16,n:i32)->i32;
 fn SetFocus(w:H)->H; fn GetFocus()->H; fn GetKeyState(n:i32)->i16;
 fn SendMessageW(w:H,m:u32,a:H,b:isize)->isize;
 fn MessageBoxW(w:H,text:W,title:W,flags:u32)->i32;
 fn SetTimer(w:H,id:H,ms:u32,cb:H)->H;
 fn LoadCursorW(h:H,n:W)->H;
}
#[link(name="kernel32",kind="raw-dylib")]
extern "system" { fn GetModuleHandleW(n:W)->H; fn ExitProcess(code:u32)->!; fn GetEnvironmentVariableW(n:W,out:*mut u16,size:u32)->u32; }
#[link(name="gdi32",kind="raw-dylib")] extern "system" {fn GetStockObject(n:i32)->H;}
#[link(name="ole32",kind="raw-dylib")] extern "system" {fn CoInitializeEx(p:H,mode:u32)->i32;fn CoTaskMemFree(p:H);}
#[link(name="WebView2Loader",kind="raw-dylib")] extern "system" {fn CreateCoreWebView2EnvironmentWithOptions(browser:W,profile:W,opts:H,cb:*const Handler)->i32;}
#[panic_handler] fn panic(_: &core::panic::PanicInfo)->!{unsafe{ExitProcess(2)}}
static mut HELP_NEXT: bool = false;
unsafe fn home_page()->W {
 if HELP_NEXT {
     HELP_NEXT=false;
     static mut GUIDE:[u16;16000]=[0;16000];
     for (slot,c) in GUIDE.iter_mut().zip(include_str!("help.html").encode_utf16()){*slot=c;}
     return GUIDE.as_ptr();
 }
 static mut HTML:[u16;8192]=[0;8192];
 for (slot,c) in HTML.iter_mut().zip(include_str!("home.html").encode_utf16()){*slot=c;}
 HTML.as_ptr()
}
#[repr(C)]
struct DrawItem {kind:u32,id:u32,item:u32,action:u32,state:u32,window:H,dc:H,rect:Rect,data:H}
#[link(name="gdi32",kind="raw-dylib")]extern "system" {
 fn CreateSolidBrush(c:u32)->H; fn SetDCBrushColor(dc:H,c:u32)->u32;
 fn SelectObject(dc:H,obj:H)->H; fn RoundRect(dc:H,x:i32,y:i32,r:i32,b:i32,w:i32,h:i32)->i32;
 fn SetBkMode(dc:H,mode:i32)->i32; fn SetTextColor(dc:H,color:u32)->u32;
 fn CreateFontW(h:i32,w:i32,e:i32,o:i32,weight:i32,it:u32,un:u32,st:u32,ch:u32,op:u32,cp:u32,q:u32,p:u32,f:W)->H;
}
#[link(name="user32",kind="raw-dylib")]extern "system" {
 fn DrawTextW(dc:H,text:W,len:i32,rect:*mut Rect,fmt:u32)->i32;
 fn InvalidateRect(w:H,r:*const Rect,erase:i32)->i32;
}
static mut FONT:H=0;
unsafe fn draw_button(item:&DrawItem){
 let dc=item.dc; let mut r=item.rect;
 let selected=item.id>=100 && item.id as usize==100+ACTIVE;
 let accent=item.id==6;
 let previous_brush=SelectObject(dc,GetStockObject(18));
 let previous_pen=SelectObject(dc,GetStockObject(8));
 SetDCBrushColor(dc,0xeeeef3);RoundRect(dc,0,0,r.right+1,r.bottom+1,0,0);
 let fill=if item.state&1!=0{0xcad1e0}else if accent{0x2849b8}else if selected{0xffffff}else{0xe7e8ec};
 SetDCBrushColor(dc,fill);RoundRect(dc,1,1,r.right-1,r.bottom-1,12,12);
 if selected{SetDCBrushColor(dc,0x395edc);RoundRect(dc,10,r.bottom-4,r.right-10,r.bottom-1,3,3);}
 let mut label=[0u16;160];let n=GetWindowTextW(item.window,label.as_mut_ptr(),160);
 let previous_font=SelectObject(dc,FONT);SetBkMode(dc,1);SetTextColor(dc,if accent{0xffffff}else{0x302c2a});
 r.left+=3;r.right-=3;DrawTextW(dc,label.as_ptr(),n,&mut r,0x8825);
 SelectObject(dc,previous_font);SelectObject(dc,previous_pen);SelectObject(dc,previous_brush);
}
fn wide<const N:usize>(s:&str)->[u16;N]{let mut out=[0;N];for (slot,c) in out[..N-1].iter_mut().zip(s.encode_utf16()){*slot=c}out}
static mut WINDOW:H=0; static mut EDIT:H=0; static mut ENV:H=0;
const MAX:usize=12;
#[derive(Clone,Copy)] struct Tab { ctrl:H,view:H,button:H }
static mut TABS:[Tab;MAX]=[Tab{ctrl:0,view:0,button:0};MAX];
static mut ACTIVE:usize=0; static mut BUSY:bool=false; static mut LAST_URL:[u16;4096]=[0;4096];
macro_rules! com {($obj:expr,$slot:expr,($($typ:ty),*) $(,$arg:expr)*)=>{{
 let obj=$obj; let vt=*(obj as *const *const usize);
 let method:unsafe extern "system" fn(H,$($typ),*)->i32=mem::transmute(*vt.add($slot));
 method(obj,$($arg),*)
}}}
#[repr(C)] struct Handler { vt:&'static Vtable,kind:u32 }
#[repr(C)] struct Vtable { query:unsafe extern "system" fn(*const Handler,*const u8,*mut *const Handler)->i32,add:extern "system" fn(H)->u32,release:extern "system" fn(H)->u32,invoke:unsafe extern "system" fn(*const Handler,i32,H)->i32 }
extern "system" fn retain(_:H)->u32{2}
unsafe extern "system" fn query(this:*const Handler,iid:*const u8,out:*mut *const Handler)->i32{
 if out.is_null(){return -2147467261} *out=ptr::null();
 let guid=ptr::read_unaligned(iid as *const u128);
 let unknown=u128::from_le_bytes([0,0,0,0,0,0,0,0,192,0,0,0,0,0,0,70]);
 let specific=if (*this).kind==0 {[0x18,0x32,0x9f,0x4e,0x29,0xc1,0x44,0x4d,0x99,0xdf,0x09,0x4a,0x1c,0xca,0x88,0xd2]}else{[0x78,0xe0,0x72,0x6c,0x0a,0x5b,0x65,0x4b,0xac,0xa1,0xf,0xf8,0x3,0x28,0xdb,0xdc]};
 if guid==unknown||guid==u128::from_le_bytes(specific){*out=this;0}else{-2147467262}
}
static VT:Vtable=Vtable{query,add:retain,release:retain,invoke:ready};
static ENV_CB:Handler=Handler{vt:&VT,kind:0}; static TAB_CB:Handler=Handler{vt:&VT,kind:1};
unsafe fn error(s:&str){MessageBoxW(WINDOW,wide::<256>(s).as_ptr(),wide::<32>("Desk Browser").as_ptr(),16);}
unsafe extern "system" fn ready(this:*const Handler,hr:i32,obj:H)->i32{
 if hr<0||obj==0{HELP_NEXT=false;BUSY=false;error("Не удалось создать окно WebView2.");return 0}
 com!(obj,1,());
 if (*this).kind==0{ENV=obj;new_tab();return 0}
 BUSY=false;
 let idx=TABS.iter().position(|t|t.ctrl==0).unwrap();
 let mut view=0;
 if com!(obj,25,(*mut H),&mut view)<0{error("WebView2 не предоставил страницу.");return 0}
 let btn=control("BUTTON","Новая вкладка",100+idx,0,4,120,28,0);
 TABS[idx]=Tab{ctrl:obj,view,button:btn};
 switch(idx); com!(view,6,(W),home_page());SetFocus(EDIT);0
}
unsafe fn new_tab(){if BUSY||ENV==0{return}if TABS.iter().all(|t|t.ctrl!=0){error("Открыто 12 вкладок. Закройте одну для продолжения.");return}
 BUSY=true;if com!(ENV,3,(H,*const Handler),WINDOW,&TAB_CB)<0{BUSY=false;error("Не удалось открыть вкладку.")}}
unsafe fn control(class:&str,title:&str,id:H,x:i32,y:i32,w:i32,h:i32,extra:u32)->H{
 let handle=CreateWindowExW(0,wide::<24>(class).as_ptr(),wide::<64>(title).as_ptr(),0x50010000|extra|if class=="BUTTON"{11}else{0},x,y,w,h,WINDOW,id,GetModuleHandleW(ptr::null()),0);
 SendMessageW(handle,0x30,FONT,1);handle
}
unsafe fn layout(){if WINDOW==0{return}let mut r=Rect::default();GetClientRect(WINDOW,&mut r);
 MoveWindow(EDIT,130,37,(r.right-260).max(60),26,1);
 let n=TABS.iter().filter(|t|t.ctrl!=0).count().max(1) as i32;
 let width=((r.right-90)/n).clamp(36,180);let mut x=82;
 for t in TABS.iter().filter(|t|t.ctrl!=0){MoveWindow(t.button,x,4,width-2,28,1);x+=width}
 let t=TABS[ACTIVE];if t.ctrl!=0{r.top=69;r.bottom=r.bottom.max(69);com!(t.ctrl,6,(Rect),r);}
}
unsafe fn switch(i:usize){if TABS[i].ctrl==0{return}let prev=TABS[ACTIVE];if prev.ctrl!=0{com!(prev.ctrl,4,(i32),0);}
 ACTIVE=i;for tab in TABS.iter().filter(|t|t.button!=0){InvalidateRect(tab.button,ptr::null(),1);}LAST_URL[0]=0;com!(TABS[i].ctrl,4,(i32),1);layout();sync();}
unsafe fn sync(){let t=TABS[ACTIVE];if t.view==0{return}
 let mut url:W=ptr::null();if com!(t.view,4,(*mut W),&mut url)>=0&&!url.is_null(){
 let mut n=0;while n<4095&&*url.add(n)!=0{n+=1}let s=core::slice::from_raw_parts(url,n);
 if LAST_URL[..n]!=*s||LAST_URL[n]!=0{LAST_URL[..n].copy_from_slice(s);LAST_URL[n]=0;
 SetWindowTextW(EDIT,if s==wide::<12>("about:blank")[..11].as_ref(){wide::<1>("").as_ptr()}else{url});}
 CoTaskMemFree(url as H);}
 let mut title:W=ptr::null();if com!(t.view,48,(*mut W),&mut title)>=0&&!title.is_null(){if *title!=0{SetWindowTextW(t.button,title);SetWindowTextW(WINDOW,title);}CoTaskMemFree(title as H);}
}
unsafe fn go(){let t=TABS[ACTIVE];if t.view==0{return}
 static mut BUFFER:[u16;2058]=[0;2058];let input=&mut BUFFER;let n=GetWindowTextW(EDIT,input.as_mut_ptr().add(8),2049) as usize;if n==0{return}
 let s=&input[8..8+n];let http=wide::<9>("https://");let plain=wide::<8>("http://");
 let pos=if s.starts_with(&http[..8])||s.starts_with(&plain[..7]){8}else{input[..8].copy_from_slice(&http[..8]);0};
 if com!(t.view,5,(W),input.as_ptr().add(pos))<0{error("Проверьте адрес сайта.");}else{com!(t.ctrl,12,(i32),0);}
}
unsafe fn close_tab(){let t=TABS[ACTIVE];if t.ctrl==0{return}com!(t.ctrl,24,());com!(t.view,2,());com!(t.ctrl,2,());DestroyWindow(t.button);TABS[ACTIVE]=Tab{ctrl:0,view:0,button:0};
 if let Some(i)=TABS.iter().position(|t|t.ctrl!=0){switch(i)}else{SetWindowTextW(EDIT,wide::<1>("").as_ptr());new_tab()}}
#[link(name="user32",kind="raw-dylib")]extern "system"{fn DestroyWindow(w:H)->i32;fn GetDlgItem(w:H,id:i32)->H;}
unsafe extern "system" fn window_proc(w:H,msg:u32,a:H,b:isize)->isize{
 match msg{0x2b if b!=0=>{draw_button(&*(b as *const DrawItem));1},5=>{layout();if EDIT!=0{let mut r=Rect::default();GetClientRect(w,&mut r);MoveWindow(GetDlgItem(w,6),r.right-124,37,78,26,1);MoveWindow(GetDlgItem(w,7),r.right-42,37,36,26,1);}0},
 0x111=>{let t=TABS[ACTIVE];match a&65535{1=>new_tab(),2=>close_tab(),3..=5 if t.view!=0=>{let slot=match a&65535{3=>40,4=>41,_=>31};com!(t.view,slot,());},6=>go(),7=>{if !BUSY && ENV!=0 && TABS.iter().any(|t|t.ctrl==0){HELP_NEXT=true;new_tab();if !BUSY{HELP_NEXT=false;}}else{error("Для справки освободите вкладку или откройте help.html из папки программы.");}},id if (100..100+MAX).contains(&id)=>switch(id-100),_=>{}}0},
 0x113=>{sync();0},2=>{PostQuitMessage(0);0},_=>DefWindowProcW(w,msg,a,b)}
}
#[no_mangle] pub unsafe extern "system" fn start()->!{
 CoInitializeEx(0,2);let class=wide::<32>("RustDeskBrowserWindow");let inst=GetModuleHandleW(ptr::null()); FONT=CreateFontW(-16,0,0,0,400,0,0,0,1,0,0,5,0,wide::<16>("Segoe UI").as_ptr());
 RegisterClassW(&Class{style:3,proc:window_proc as *const () as usize,cls_extra:0,wnd_extra:0,instance:inst,icon:0,cursor:LoadCursorW(0,32512 as W),brush:CreateSolidBrush(0xeeeef3),menu:ptr::null(),name:class.as_ptr()});
 WINDOW=CreateWindowExW(0,class.as_ptr(),wide::<32>("Desk Browser").as_ptr(),0x02cf0000,0x80000000u32 as i32,0,1190,800,0,0,inst,0);
 if WINDOW==0{ExitProcess(1)}
 control("BUTTON","+",1,6,4,34,28,0);control("BUTTON","×",2,43,4,34,28,0);
 for (i,label) in ["←","→","↻"].iter().enumerate(){control("BUTTON",label,3+i,6+40*i as i32,37,36,26,0);}
 EDIT=control("EDIT","",10,130,37,600,26,0x00800080);control("BUTTON","Открыть",6,1040,37,78,26,0);control("BUTTON","?",7,1122,37,36,26,0);
 ShowWindow(WINDOW,3);layout();
 let mut profile=[0u16;1024];let n=GetEnvironmentVariableW(wide::<32>("LOCALAPPDATA").as_ptr(),profile.as_mut_ptr(),950) as usize;
 if n==0||n>=950{error("Не удалось открыть локальный профиль.");ExitProcess(1)}
 for(i,c)in "\\DeskBrowserProfile".encode_utf16().enumerate(){profile[n+i]=c}
 if CreateCoreWebView2EnvironmentWithOptions(ptr::null(),profile.as_ptr(),0,&ENV_CB)<0{error("Требуется Microsoft Edge WebView2 Runtime.");ExitProcess(1)}
 SetTimer(WINDOW,1,400,0);let mut msg=[0usize;8];
 while GetMessageW(msg.as_mut_ptr(),0,0,0)>0{if msg[1] as u32==0x100{let key=msg[2];if key==13&&GetFocus()==EDIT{go();continue}
 if GetKeyState(17)<0&&key==76{SetFocus(EDIT);SendMessageW(EDIT,0xb1,0,-1);continue}}
 TranslateMessage(msg.as_ptr());DispatchMessageW(msg.as_ptr());}ExitProcess(0)
}

#[no_mangle] pub static _fltused:i32=0;