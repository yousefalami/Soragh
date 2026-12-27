#include <math.h>
#include "core.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int bad; 
#define CK(x) do{ if(!(x)){bad++;printf("FAIL %d: %s\n",__LINE__,#x);} }while(0)
static uint8_t g[300*430];
static void rect(int x0,int y0,int x1,int y1,int v){for(int y=y0;y<y1;y++)for(int x=x0;x<x1;x++)g[y*300+x]=v;}
static void text(int x0,int y0,int x1,int y1){for(int y=y0;y<y1;y++)if((y-y0)%12<6)for(int x=x0;x<x1;x++)if((x*7+y*3)%5<2)g[y*300+x]=40;}
static int nearb(int*b,int x0,int y0,int x1,int y1){int e[4]={x0,y0,x1,y1};for(int i=0;i<4;i++)if(abs(b[i]-e[i])>7){printf("got %d %d %d %d\n",b[0],b[1],b[2],b[3]);return 0;}return 1;}
// VQLetter strings from code points, confidence per letter as a digit
static long letters(VQLetter*s,const uint32_t*c,long n,const char*conf){for(long i=0;i<n;i++)s[i]=(VQLetter){c[i],conf?(float)(conf[i]-'0')/10+.05f:.99f,(float)(10*(n-i))};return n;}
static int same(const VQLetter*s,long n,const uint32_t*c,long m){if(n!=m)return 0;for(long i=0;i<n;i++)if(s[i].c!=c[i])return 0;return 1;}
#define LEN(a) ((long)(sizeof(a)/sizeof*(a)))
int main(void){
  CK(vq_fold(0x64A)==0x6CC);CK(vq_fold(0x643)==0x6A9);CK(vq_fold(0x622)==0x627);CK(vq_fold(0x200C)==0);
  CK(vq_fold(0x6F5)=='5');CK(vq_fold(0x665)=='5');CK(vq_fold(0x64E)==0);CK(vq_fold(0x67E)==0x67E);CK(vq_fold('\n')==' ');CK(vq_loose(0x67E)==0x628);CK(vq_loose(0x6AF)==0x6A9);CK(vq_loose(0x6CC)==0x6CC);
  uint32_t t[]={1,2,1,2,3},q[]={1,2,3};CK(vq_find(t,5,q,3,0)==2);CK(vq_find(t,5,q,3,3)==-1);CK(vq_find(t,2,q,3,0)==-1);
  {uint32_t u[]={0x6CC,0x647,0x644,' ',0x628,0x633},pe1[]={0x67E,0x647},pe2[]={0x67E,0x633},ye[]={0x6CC,0x633},sp[]={' ',0x67E,' ',0x647,0x644,0x628};long e=0;   // pe read as yeh, pe read as be
   CK(vq_find_loose(u,6,pe1,2,0,&e)==0);CK(vq_find_loose(u,6,pe2,2,0,&e)==4);CK(vq_find_loose(u,6,ye,2,0,&e)==-1);CK(vq_find_loose(u,6,pe1,2,1,&e)==-1);CK(vq_find_loose(u,1,pe1,2,0,&e)==-1);
   CK(vq_find_loose(u,6,sp,6,0,&e)==-1);CK(vq_find_loose(u,6,sp,5,0,&e)==0&&e==3);   // spaces in the query may be missing in the text
   uint32_t v[]={0x648,0x637,0x646,' ',0x628,0x631},vp[]={0x637,0x646,' ',0x67E,0x631},vg[]={0x637,0x646,0x67E};CK(vq_find_loose(v,6,vp,5,0,&e)==1&&e==6);CK(vq_find_loose(v,6,vg,3,0,&e)==-1);}
  CK(vq_persian(0x649)==0x6CC);CK(vq_persian(0x643)==0x6A9);CK(vq_persian(0x664)==0x6F4);CK(vq_persian(0x629)==0x6C0);CK(vq_fold(vq_persian(0x629))==vq_fold(0x629));CK(vq_persian('a')=='a');
  {uint32_t fa[]={0x627,0x633,0x62A,' ',0x627,0x644,0x627,0x633,0x644,0x627,0x645,' ',0x627,0x632},ar[]={0x627,0x644,0x641,0x635,0x644,' ',0x641,0x6CC};
   CK(!vq_looks_arabic(fa,14));CK(vq_looks_arabic(ar,8));CK(vq_looks_arabic(ar,5));CK(!vq_looks_arabic(ar,0));CK(!vq_looks_arabic(fa,1));}
  // "yhlwy w jnk 225" (Arabic model) against "pahlavi va chang 465", with other spaces and one letter missing
  {uint32_t l[]={0x64A,0x647,0x644,0x648,0x649,' ',0x648,0x62C,0x646,0x643,' ',0x662,0x662,0x665},s[]={0x67E,0x647,0x644,0x6CC,' ',0x648,' ',0x686,0x646,0x6AF,' ',0x6F4,0x6F6,0x6F5};
   CK(vq_repair(l,14,s,14)==5);CK(l[0]==0x67E&&l[4]==0x649&&l[7]==0x686&&l[9]==0x6AF&&l[11]==0x6F4&&l[12]==0x6F6&&l[13]==0x665);CK(vq_repair(l,14,s,0)==0);CK(vq_repair(l,0,s,14)==0);}
  // 25/2/8 is corrected to 25/6/8, 11971 next to it is left alone; two candidates: no change; 1935 never becomes 1435
  {uint32_t l[]={'2','5','/','2','/','8',' ','1','1','9','7','1'},s[]={'1','1','9','7','1',' ','2','5','/',0x6F6,'/','8'};CK(vq_repair(l,12,s,12)==1&&l[3]==0x6F6&&l[10]=='7');}
  {uint32_t l[]={'3'},s[]={'4',' ','6'};CK(vq_repair(l,1,s,3)==0);}
  {uint32_t l[]={'1','9','3','5'},s[]={'1','4','3','5'};CK(vq_repair(l,4,s,4)==0);}
  {uint32_t l[]={0x639,0x632,0x64A,0x632},s[]={0x639,0x632,0x67E,0x632};CK(vq_repair(l,4,s,4)==0);}                      // aziz keeps its yeh
  for(int k=0;k<3000;k++){uint32_t l[40],s[40],o[40],al[]={0x64A,0x628,0x62C,0x643,0x67E,0x6AF,0x200C,' ',0x664,0x6F6,'2',0x627};int n=rand()%40,m=rand()%40,c=0;for(int i=0;i<n;i++)o[i]=l[i]=al[rand()%12];for(int i=0;i<m;i++)s[i]=al[rand()%12];
   int r=vq_repair(l,n,s,m);for(int i=0;i<n;i++)c+=l[i]!=o[i];CK(r==c);}
  {uint32_t v[]={0x6AF,0x627,0x648,' ',0x648},q[]={0x6AF,' ',0x627,0x648},l[]={0x6A9,0x627};long e=0;CK(vq_find_spaced(v,5,q,4,0,&e)==0&&e==3);CK(vq_find_spaced(v,5,l,2,0,&e)==-1);}   // exact letters
  // visual order: "123 ba (ab c)" comes out reversed, numbers and Latin words keep their direction, brackets turn
  {VQLetter s[16];uint32_t v[]={'2','5','/','6',' ','(','a','b',' ','c',')',' ',0x628,0x627},w[]={0x627,0x628,' ','(','a','b',' ','c',')',' ','2','5','/','6'};letters(s,v,14,0);vq_reading_letters(s,14);CK(same(s,14,w,14));
   uint32_t li[]={0x6F7,0x6F8,0x60C,0x6F7,0x6F5,' ',0x62C},lo[]={0x62C,' ',0x6F7,0x6F5,0x60C,0x6F7,0x6F8};letters(s,li,7,0);vq_reading_letters(s,7);CK(same(s,7,lo,7));   // 75,78 with a Persian comma
   uint32_t ni[]={0x6F9,0x6F7,' ',0x6F8,0x6F0},no[]={0x6F8,0x6F0,' ',0x6F9,0x6F7};letters(s,ni,5,0);vq_reading_letters(s,5);CK(same(s,5,no,5));   // 80 97, only numbers
   uint32_t en[]={'a','b',' ','1'};letters(s,en,4,0);vq_reading_letters(s,4);CK(same(s,4,en,4));vq_reading_letters(s,0);}
  // three readings of "ayande va giah": the other two agree on yeh, but they may not take away dots or change numbers
  {VQLetter s[40];long n;
   uint32_t k[]={0x628,0x648,0x646,0x62C,0x647,' ',0x648,' ',0x6A9,0x627,0x647,' ',0x6F1,0x6F4},a[]={0x64A,0x648,0x646,0x62C,0x647,' ',0x648,' ',0x643,0x627,0x647,' ',0x661,0x663},p[]={0x6CC,0x648,0x646,0x62C,0x647,' ',0x648,' ',0x6A9,0x627,0x647,' ',0x6F1,0x6F3};
   uint32_t r[14];memcpy(r,k,sizeof r);r[0]=0x6CC;
   n=letters(s,k,14,"69999999999999");CK(vq_vote(s,&n,40,a,14,p,14)==1&&same(s,n,r,14));                       // bunje -> yunje, 14 stays 14
   n=letters(s,k,14,0);CK(vq_vote(s,&n,40,a,14,p,14)==0&&same(s,n,k,14));                                       // sure of it: no vote
   a[0]=0x628;n=letters(s,k,14,"69999999999999");CK(vq_vote(s,&n,40,a,14,p,14)==0);                             // the others disagree
   a[0]=0x628;p[0]=0x628;a[3]=p[3]=0x62D;n=letters(s,k,14,"99949999999999");CK(vq_vote(s,&n,40,a,14,p,14)==0);  // jim never becomes hah
   n=letters(s,k,14,0);CK(vq_vote(s,&n,40,a,0,p,14)==0);n=0;CK(vq_vote(s,&n,40,a,14,p,14)==0);}
  // spaces: added where both others have one, dropped where neither has and s was unsure; 7.9 is 709
  {VQLetter s[40];long n;
   uint32_t k[]={0x62F,0x631,0x633,0x627,0x6CC,' ',0x647,' ',0x6F7,'.',0x6F9},a[]={0x62F,0x631,' ',0x633,0x627,0x64A,0x647,' ',0x667,0x660,0x669},p[]={0x62F,0x631,0x200C,0x633,0x627,0x6CC,0x647,' ',0x6F7,0x6F0,0x6F9},r[]={0x62F,0x631,0x200C,0x633,0x627,0x6CC,0x647,' ',0x6F7,0x6F0,0x6F9};
   n=letters(s,k,11,"99999399999");s[9].conf=.5f;CK(vq_vote(s,&n,12,a,11,p,11)==3&&same(s,n,r,11));
   n=letters(s,k,11,"99999999999");s[9].conf=.5f;CK(vq_vote(s,&n,11,a,11,p,11)==1&&n==11);}                    // no room, and a sure space
  // a word s could not make out is taken from the other reading; numbers never are
  {VQLetter s[40];long n;
   uint32_t k[]={0x62F,0x62F,' ',0x62F,0x631,' ',0x634,0x645,0x627,0x631,0x647,' ',0x6F1,0x6F9},o[]={0x645,0x64A,' ',0x634,0x648,0x62F,' ',0x62F,0x631,' ',0x634,0x645,0x627,0x631,0x647,' ',0x661,0x662},r[]={0x645,0x6CC,' ',0x634,0x648,0x62F,' ',0x62F,0x631,' ',0x634,0x645,0x627,0x631,0x647,' ',0x6F1,0x6F9};
   n=letters(s,k,14,"44999999999922");CK(vq_replace_doubtful(s,&n,40,o,18)==1&&same(s,n,r,18));for(long i=1;i<n;i++)CK(s[i].x<=s[i-1].x);
   n=letters(s,k,14,"99999999999999");CK(vq_replace_doubtful(s,&n,40,o,18)==0&&n==14);n=letters(s,k,14,"44999999999999");CK(vq_replace_doubtful(s,&n,14,o,18)==0&&n==14);}
  {uint32_t a[]={0x6AF,0x627,0x648},c[]={0x643,0x627,0x648},d[]={0x645};CK(vq_agreement(a,3,c,3)==1);CK(vq_agreement(a,3,d,1)==0);CK(vq_agreement(a,0,c,3)==0);}
  for(int k=0;k<6000;k++){VQLetter s[60];uint32_t a[40],p[40],al[]={0x64A,0x628,0x62C,0x643,0x67E,0x6AF,0x200C,' ',0x664,0x6F6,'.',0x627,0x64B,'a','('};long n=rand()%40,na=rand()%40,np=rand()%40;int near=k&1;
   for(long i=0;i<n;i++)s[i]=(VQLetter){al[rand()%15],(float)(rand()%100)/100,(float)(rand()%500)};for(long i=0;i<na;i++)a[i]=near&&i<n&&rand()%9?s[i].c:al[rand()%15];for(long i=0;i<np;i++)p[i]=near&&i<n&&rand()%9?s[i].c:al[rand()%15];
   vq_reading_letters(s,n);long room=n+rand()%20;if(room>60)room=60;vq_vote(s,&n,room,a,na,p,np);CK(n>=0&&n<=room);vq_replace_doubtful(s,&n,room,a,na);CK(n>=0&&n<=room);}
  // a column of ten slanted lines without the fifth, next to a full column
  {double q[24][6],o[8][6];int after[8],n=0;for(int c=0;c<2;c++)for(int i=0;i<10;i++){if(!c&&i==4)continue;double x=20+c*200,y=20+i*30;double t[6]={x,y,x+(!c&&i==3?90:170),y+(!c&&i==3?90:170)*.05,x,y+18};memcpy(q[n++],t,sizeof t);}
   CK(vq_missing_lines(q,n,o,after,8)==1&&after[0]==3);CK(o[0][0]==20&&o[0][2]==190&&fabs(o[0][1]-140)<1&&fabs(o[0][3]-148.5)<1&&fabs(o[0][5]-158)<1);CK(vq_missing_lines(q,n,o,after,0)==0);CK(vq_missing_lines(q,3,o,after,8)==0);
   double sg[6]={150,140,195,142,150,158};memcpy(q[n],sg,sizeof sg);CK(vq_missing_lines(q,n+1,o,after,8)==0);          // a signature stands there
   double si[6]={178,146,240,150,178,164};memcpy(q[n],si,sizeof si);CK(vq_missing_lines(q,n+1,o,after,8)==1&&o[0][2]<178);  // or only reaches in
   for(int i=4;i<n;i++){q[i][1]+=i<9?200:0;q[i][3]+=i<9?200:0;q[i][5]+=i<9?200:0;}CK(vq_missing_lines(q,n,o,after,8)==0);  // a big gap is a gap
   // the ink there: a word, nothing, faint, a rule
   double p[6]={20,140,190,140,20,158},be[6]={20,110,190,110,20,128};memset(g,240,sizeof g);for(int y=113;y<125;y++)for(int x=24;x<186;x++)if(x%6<2)g[y*300+x]=30;
   double t[6];memcpy(t,p,sizeof t);CK(!vq_trim_line(g,300,430,be,t));
   for(int y=143;y<155;y++)for(int x=120;x<186;x++)if(x%6<2)g[y*300+x]=200;CK(!vq_trim_line(g,300,430,be,t));
   for(int y=143;y<155;y++)for(int x=120;x<186;x++)if(x%6<2)g[y*300+x]=40;CK(vq_trim_line(g,300,430,be,t)&&t[0]>110&&t[0]<=120&&t[2]==190&&t[4]>110);
   for(int y=140;y<158;y++)memset(g+y*300+20,y==148||y==149?30:240,170);memcpy(t,p,sizeof t);CK(!vq_trim_line(g,300,430,be,t));}
  for(int k=0;k<3000;k++){double q[12][6],o[5][6];int after[5],n=rand()%13;for(int i=0;i<n;i++){double x=rand()%300-20,y=rand()%430-20,w=rand()%200,h=rand()%30,d=rand()%21-10;double t[6]={x,y,x+w,y+d,x,y+h};memcpy(q[i],t,sizeof t);}
   int m=vq_missing_lines(q,n,o,after,5);CK(m>=0&&m<=5);for(int i=0;i<m;i++){CK(after[i]>=0&&after[i]<n);vq_trim_line(g,300,430,q[after[i]],o[i]);}}
  {uint32_t a[]={0x6F1,0x6F9,0x6F1,0x60C,' ',0x6F2,'-',0x6F3},b[]={0x6F1,0x6F9,0x628},c[]={0x6F1},d[]={0x661,0x662,0x663,0x628};
   CK(vq_mostly_digits(a,8)&&!vq_mostly_digits(b,3)&&!vq_mostly_digits(c,1)&&vq_mostly_digits(d,4)&&!vq_mostly_digits(a,0));}
  // a web site's stamp is no text of the page
  {uint32_t a[]={'x','.','i','r','\n','p',' ','3','\n',0x6A9,0x648,'\r','\n'},b[]={'q','\n','X'+32,'.','i','r',' ','\n','p','7'},c[]={'x','.','i'};
uint32_t d[]={0x643,0x648};
   #define OWN(p,n,q,m) vq_own_text(p,n,(const uint32_t*const[]){q},(long[]){m},1,1)
   CK(OWN(a,13,b,10)==2);CK(OWN(a,13,b,0)==8);CK(OWN(a,4,c,3)==4);CK(OWN(c,3,a,4)==3);CK(OWN(a,13,a,13)==0);CK(OWN(a,0,b,10)==0);CK(OWN(a+9,2,d,2)==0);
   const uint32_t*two[]={b,c,a};long len[]={10,3,13};CK(vq_own_text(a,13,two,len,3,2)==2&&vq_own_text(a,13,two,len,2,2)==8&&vq_own_text(a,13,two,len,0,1)==8);}
  // cutting a line out of a page: a slanted box, and back to the page
  {double tl[2]={50,60},tr[2]={130,120},bl[2]={44,68},p[2];VQCut c=vq_cut(tl,tr,bl,0,0);CK(c.w==100&&c.h==10);vq_cut_point(c,100,0,p);CK(abs((int)(p[0]-130))<=1&&abs((int)(p[1]-120))<=1);vq_cut_point(c,0,10,p);CK(p[0]>43.9&&p[0]<44.1&&p[1]>67.9&&p[1]<68.1);
   VQCut m=vq_cut(tl,tr,bl,.5,1);CK(m.w==120&&m.h==20);vq_cut_point(m,10,5,p);CK(p[0]>49.9&&p[0]<50.1&&p[1]>59.9&&p[1]<60.1);CK(vq_cut(tl,tl,bl,0,0).w==0);
   memset(g,200,sizeof g);static uint8_t o[4000];vq_cut_pixels(g,300,430,m,o);CK(o[0]==200&&o[m.w*m.h-1]==200);double far0[2]={-500,-500},far1[2]={-400,-500},far2[2]={-500,-490};vq_cut_pixels(g,300,430,vq_cut(far0,far1,far2,0,0),o);CK(o[5]==255);}
  // two lines in one box are taken apart, a big headline and a line of the usual height are not
  {double q[6]={20,100,280,100,20,150},o[2][6];memset(g,230,sizeof g);for(int y=0;y<430;y++)for(int x=30;x<270;x++)if(((y>=108&&y<118)||(y>=133&&y<143))&&x%7<4)g[y*300+x]=20;
   CK(vq_split_line(g,300,430,q,18,o)&&o[0][1]==100&&o[0][5]>=118&&o[0][5]<=133&&o[1][1]==o[0][5]&&o[1][5]==150&&o[1][0]==20&&o[1][2]==280);CK(!vq_split_line(g,300,430,q,30,o));
   for(int x=30;x<270;x+=3)g[125*300+x]=20;CK(vq_split_line(g,300,430,q,18,o));
   memset(g,230,sizeof g);CK(!vq_split_line(g,300,430,q,18,o));for(int y=108;y<143;y++)for(int x=30;x<270;x++)if(x%21<(y>125&&y<135?18:9))g[y*300+x]=20;CK(!vq_split_line(g,300,430,q,18,o));}
  for(int k=0;k<500;k++){double q[6],o[2][6];for(int i=0;i<6;i++)q[i]=rand()%500-50;for(int i=0;i<300*430;i+=1+rand()%9)g[i]=(uint8_t)rand();vq_split_line(g,300,430,q,5+rand()%20,o);}
  // a bent line of 10 rows between two others becomes straight again
  {enum{W=400,H=70};static uint8_t l[W*H],o[2*W*H];static VQColumn c[2*W];int band[2];memset(l,230,sizeof l);
   for(int x=0;x<W;x++){double u=2.*x/W-1;int m=35+(int)(9*u+8*u*u);for(int k=-1;k<2;k++)for(int y=m-5+k*30;y<m+5+k*30;y++)if(y>=0&&y<H&&x%7<4)l[y*W+x]=20;}
   int n=vq_straighten(l,W,H,o,c,band);CK(n>=W&&n<W*5/4);CK(band[1]-band[0]>=9&&band[1]-band[0]<=16);int in=0,all=0;for(int y=band[0];y<band[1];y++)for(int x=0;x<n;x++)in+=o[y*2*W+x]<125;for(int x=0;x<W;x++)all+=x%7<4?10:0;CK(in>all*85/100&&in<all*115/100);
   int mid=(band[0]+band[1])/2;for(int x=10;x<n-10;x+=20){double px=c[x].x+mid*c[x].dx,py=c[x].y+mid*c[x].dy,u=2*px/W-1;CK(py>35+9*u+8*u*u-4&&py<35+9*u+8*u*u+4);}
   static float f[48*512];int w=vq_line_input(o,2*W,n,H,band[0]-2,band[1]+2,48,512,f);CK(w==512);CK(vq_line_input(o,2*W,n,H,0,H,48,512,f)<512);CK(vq_line_input(o,2*W,n,H,9,9,48,512,f)==0);for(int i=0;i<48*512;i++)CK(f[i]>=0&&f[i]<=1);}
  for(int k=0;k<300;k++){static uint8_t l[260*90],o[2*260*90];static VQColumn c[520];static float f[48*256];int band[2],w=1+rand()%260,h=1+rand()%90,lim=1+rand()%256;for(int i=0;i<w*h;i++)l[i]=(uint8_t)(rand()%lim);int n=vq_straighten(l,w,h,o,c,band);CK(n>=1&&n<=2*w&&band[0]>=0&&band[0]<band[1]&&band[1]<=h);
   int r=vq_line_input(o,2*w,n,h,band[0]-5,band[1]+5,48,256,f);CK(r>=8&&r<=256);}
  int b[4];
  memset(g,235,sizeof g);CK(!vq_content_box(g,300,430,b));                                  // blank
  text(50,60,250,370);CK(vq_content_box(g,300,430,b)&&nearb(b,50,60,250,370));              // plain
  // similar spelling: dots cost half a letter, a match with mistakes is a whole word or has an ending, numbers must be right
  #define U(name,s) uint32_t name[200];long name##n=0;for(const char*z=s;*z;){uint32_t u=(unsigned char)*z++;if(u>=0xC0)u=(u&31)<<6|(*z++&63);name[name##n++]=vq_fold(u);}
  {U(v,"در کتابخانه کنابها و کباب دیدم نه کتابی");U(q,"کتاب");long e=0,p=vq_find_similar(v,vn,q,qn,0,&e);CK(p==3&&e==7);p=vq_find_similar(v,vn,q,qn,p+1,&e);CK(p==12&&e==16);p=vq_find_similar(v,vn,q,qn,p+1,&e);CK(p==21&&e==25);p=vq_find_similar(v,vn,q,qn,p+1,&e);CK(p==34&&e==38);CK(vq_find_similar(v,vn,q,qn,p+1,&e)==-1);}
  {U(v,"رسید تاریح 1346 1345 آذربا یجان");U(a,"تاریخ");U(b,"1347");U(c,"آذربایجان");U(d,"رشید");U(f,"از");long e=0;CK(vq_find_similar(v,vn,b,bn,0,&e)==-1);CK(vq_find_similar(v,vn,a,an,0,&e)==5&&e==10);CK(vq_find_similar(v,vn,c,cn,0,&e)==21&&e==vn);CK(vq_find_similar(v,vn,d,dn,0,&e)==0&&e==4);CK(vq_find_similar(v,vn,f,fn,0,&e)==-1);CK(vq_find_similar(v,vn,a,0,0,&e)==-1&&vq_find_similar(v,0,a,an,0,&e)==-1);}
  // words near each other: the shortest passages, not overlapping
  {uint32_t v[]={'a',' ','x',' ','x',' ','b',' ','a',' ','b',' ','x',' ','x',' ','x',' ','a'};VQPlace p[]={{18,19,0},{6,7,1},{0,1,0},{10,11,1},{8,9,0}};long o[5][2];
   CK(vq_near(v,19,p,5,2,4,o,5)==2&&o[0][0]==0&&o[0][1]==1&&o[1][0]==2&&o[1][1]==3&&p[4].from==18);CK(vq_near(v,19,p,5,2,3,o,5)==1&&p[o[0][0]].from==6&&p[o[0][1]].from==8);
   CK(vq_near(v,19,p,5,2,4,o,1)==1);CK(vq_near(v,19,p,5,3,9,o,5)==0);CK(vq_near(v,19,p,0,1,9,o,5)==0);CK(vq_near(v,19,p,5,33,9,o,5)==0);}
  text(140,395,160,401);CK(vq_content_box(g,300,430,b)&&nearb(b,50,60,250,401));            // page number kept
  rect(0,0,14,430,5);rect(292,0,300,430,5);CK(vq_content_box(g,300,430,b)&&nearb(b,50,60,250,401)); // black scan edges
  rect(20,200,22,202,10);CK(vq_content_box(g,300,430,b)&&nearb(b,50,60,250,401));           // dust
  memset(g,150,sizeof g);text(50,60,140,370);text(160,60,250,370);CK(vq_content_box(g,300,430,b)&&nearb(b,50,60,250,370)); // two columns, dark paper
  CK(!vq_content_box(g,8,8,b));
  // rotation: there and back, and a known corner
  for(int r=0;r<360;r+=90){double q[4]={10,20,40,90};vq_to_upright(r,q);CK(q[0]<q[2]&&q[1]<q[3]);vq_from_upright(r,q);CK(q[0]==10&&q[1]==20&&q[2]==40&&q[3]==90);}
  {double q[4]={10,20,40,90};vq_to_upright(90,q);CK(q[0]==20&&q[2]==90&&q[1]==-40&&q[3]==-10);}
  // reading order: title, then right column, then left column; footer last
  {double L[12][4]={{10,900,290,930}};int k=1,o[12];for(int i=0;i<5;i++){double y=800-i*30;L[k][0]=10;L[k][1]=y;L[k][2]=140;L[k++][3]=y+20;L[k][0]=160;L[k][1]=y;L[k][2]=290;L[k++][3]=y+20;}
   L[11][0]=140;L[11][1]=100;L[11][2]=160;L[11][3]=115;
   int e[12]={0,2,4,6,8,10,1,3,5,7,9,11},e2[12]={0,1,3,5,7,9,2,4,6,8,10,11};
   vq_reading_order((const double(*)[4])L,12,1,o);CK(!memcmp(o,e,sizeof e));
   vq_reading_order((const double(*)[4])L,12,0,o);CK(!memcmp(o,e2,sizeof e2));}
  // single column of overlapping lines, given shuffled, one line in two pieces
  {double L[8][4];int o[8],src[8]={3,0,6,1,5,2,4,7};for(int i=0;i<7;i++){int r=src[i];L[i][0]=10;L[i][2]=290;L[i][1]=500-r*18;L[i][3]=L[i][1]+20;}
   L[7][0]=10;L[7][2]=100;L[7][1]=501;L[7][3]=520;L[1][0]=120;vq_reading_order((const double(*)[4])L,8,1,o);int e[8]={1,7,3,5,0,6,4,2};CK(!memcmp(o,e,sizeof e));}
  // newspaper: a headline over columns 1 and 2, columns that nearly touch, column 3 with a headline half way
  {double L[33][4];int o[33],k=0,e[33],m=0;
   #define LINE(a,b,y) (L[k][0]=a,L[k][2]=b,L[k][1]=y,L[k++][3]=(y)+10)
   for(int i=0;i<10;i++){LINE(201,300,500-i*13);LINE(100,199,503-i*13);LINE(0,98,520-i*13-(i>4)*20);}
   LINE(100,300,520);LINE(2,97,452);LINE(100,300,360);
   e[m++]=30;for(int i=0;i<10;i++)e[m++]=3*i;for(int i=0;i<10;i++)e[m++]=3*i+1;e[m++]=32;for(int i=0;i<5;i++)e[m++]=3*i+2;e[m++]=31;for(int i=5;i<10;i++)e[m++]=3*i+2;
   vq_reading_order((const double(*)[4])L,33,1,o);CK(!memcmp(o,e,sizeof e));}
  // two columns; in the right one something is printed over rows 4 to 10: found in two pieces, and row 7 only in part
  {double L[40][4];int o[40],k=0,e[40],m=0,left[15];
   for(int i=0;i<15;i++){int y=500-i*13;
    if(i<4||i>10)LINE(120,300,y);else{int x=180+(i%3)*20;if(i!=7)LINE(x+6,300,y);LINE(120,x,y+2);}
    left[i]=k;LINE(0,112,y);}
   for(int i=0,j=0;j<k;j++){if(j==left[i])i++;else e[m++]=j;}for(int i=0;i<15;i++)e[m++]=left[i];
   vq_reading_order((const double(*)[4])L,k,1,o);CK(m==k&&!memcmp(o,e,(size_t)k*sizeof(int)));}
  {double l[4]={0,0,100,10},s[4];vq_slice(l,10,0,3,1,s);CK(s[0]==70&&s[2]==100);vq_slice(l,10,0,3,0,s);CK(s[0]==0&&s[2]==30);}
  {VQWord w[3]={{0,0,10,10,0,1,0,0},{20,0,30,10,2,1,0,0},{0,20,10,30,4,1,1,0}};double d;CK(vq_nearest_word(w,3,25,5,&d)==1&&d==0);CK(vq_nearest_word(w,3,13,4,&d)==0&&d==3);CK(vq_nearest_word(w,3,5,19,&d)==2);CK(vq_nearest_word(w,0,5,19,&d)==-1);}
  {const char*s="level\tpage_num\tx\n1\t1\t0\t0\t0\t0\t0\t0\t9\t9\t-1\t\n4\t1\t1\t1\t1\t0\t5\t6\t7\t8\t-1\t\n5\t1\t1\t1\t1\t1\t5\t6\t7\t8\t96.55\tab\n5\t1\t1\t1\t1\t2\t5\t6\t7\t8\t20\t \n5\t1\t1\t1\t1\t3\t1\t2\t3\t4\t50.1\tc";
   long p=0,n=(long)strlen(s);VQTsv w={0};CK(vq_next_tsv(s,n,&p,&w)&&w.left==5&&w.height==8&&w.conf==96&&w.len==2&&w.line==1);CK(vq_next_tsv(s,n,&p,&w)&&w.len==1&&w.text[0]=='c');CK(!vq_next_tsv(s,n,&p,&w));}
  srand(1);
  for(int k=0;k<20000;k++){uint32_t v[80],q[12];int n=rand()%80,m=rand()%12;for(int i=0;i<n;i++)v[i]=(uint32_t[]){' ',0x628,0x62A,0x627,'1','.'}[rand()%6];for(int i=0;i<m;i++)q[i]=(uint32_t[]){' ',0x628,0x62A,0x627,'1'}[rand()%5];
   long e=0,p=-1,o[9][2];while((p=vq_find_similar(v,n,q,m,p+1,&e))>=0)CK(p<e&&e<=n);
   VQPlace w[9];int c=rand()%10,T=1+rand()%3;for(int i=0;i<c;i++){w[i].from=n?rand()%n:0;w[i].to=w[i].from+1;w[i].term=rand()%T;}long f=vq_near(v,n,w,c,T,1+rand()%9,o,9);for(long i=0;i<f;i++)CK(o[i][0]<=o[i][1]&&o[i][1]<c&&(!i||o[i][0]>o[i-1][1]));}
  for(int k=0;k<2000;k++){static double L[60][4];int n=rand()%60,o[60],seen[60]={0};for(int i=0;i<n;i++){L[i][0]=rand()%300;L[i][1]=rand()%500;L[i][2]=L[i][0]+1+rand()%200;L[i][3]=L[i][1]+1+rand()%30;}vq_reading_order((const double(*)[4])L,n,k&1,o);for(int i=0;i<n;i++)seen[o[i]]++;for(int i=0;i<n;i++)CK(seen[i]==1);}
  for(int k=0;k<20000;k++){char s[60];int n=rand()%60;for(int i=0;i<n;i++)s[i]="0123456789\t\t\t\n-.a "[rand()%19];long p=0;VQTsv w={0};while(vq_next_tsv(s,n,&p,&w))CK(w.text>=s&&w.text+w.len<=s+n);}
for(int k=0;k<3000;k++){int w=1+rand()%300,h=1+rand()%430;for(int i=0;i<w*h;i++)g[i]=rand()%(1+rand()%256);if(vq_content_box(g,w,h,b))CK(b[0]>=0&&b[1]>=0&&b[2]<=w&&b[3]<=h&&b[0]<b[2]&&b[1]<b[3]);}
  puts(bad?"FAILED":"ALL OK");return bad!=0;}
