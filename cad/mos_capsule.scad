// MAL Pro. Millimetres, display +Z and USB +Y. Parts share assembled coordinates.
part = 7; // shell, left, right, clip, flap, optic, latch, assembly
$fn = 240;
rear = 3.25;
snap = 0.35;
boss = 2.5;
shadow = 0.4;
module back(){translate([0,0,-rear]) children();}
module seam(){ translate([0,0,split-shadow/2]) linear_extrude(shadow) difference(){ square(100,center=true);outline(0.65); } }
eps = 0.01;
gap = 0.25;
depth = 30;
split = 27.6;
logo_depth = 0.55;
foam = 2;
board = [25,48,13.5]; // larger of order and datasheet in each direction
axis_y = 28;
axis_z = 3.25;
pin = 2.1;
slot = 2.0; // 1.5 for 1.0 sheet stock only, NOT SLM
tongue = slot - 2*gap;
usb_z = 21.9;
window_y = -15;
assert(split-10 >= board.z+2*foam);
module rr(w,h,r) { offset(r) square([w-2*r,h-2*r],center=true); }
module along_y(a,b) { translate([0,b,0]) rotate([90,0,0]) linear_extrude(b-a) children(); }
module along_x(w) { rotate([90,0,90]) linear_extrude(w,center=true) children(); }
module slab(a,b){ translate([-50,-50,a]) cube([100,100,b-a]); }
module outline(i=0) { rr(38-2*i,72-2*i,12-i); }
module envelope() {
  hull() for(a=[0:360/$fn:90]) {
    d=3.5*(1-sin(a)); h=3.5*(1-cos(a));
    for(z=[7.5-rear+h,depth-h-eps]) translate([0,0,z]) linear_extrude(eps) outline(d);
  }
}
module ring(i,w){ difference(){outline(i); outline(i+w);} }
module corners(){ for(x=[-10.4,10.4],y=[-29,29]) translate([x,y,0]) children(); }
module hinge(d,w){ translate([0,axis_y,axis_z]) rotate([0,90,0]) cylinder(d=d,h=w,center=true); }
module key(x){translate([x,16,18.5]) rotate([0,90,0]) children();}
module shell(){
  difference(){
    union(){
      intersection(){envelope(); slab(7-rear,split);}
      back() for(x=[-6.9,6.9]) translate([x,0,0]) hull(){
        hinge(pin+2*2.6,3.8);
        translate([0,28.5,9]) cube([3.8,8,1],center=true);
      }
      // Clearance beneath stainless cam and the positive retaining ledge.
      back() translate([0,-35,8.9]) along_x(12) offset(r=0.5) square([3,2.4],center=true);
    }
    back() hinge(pin,24);
    seam();
    // Seat for a 15 x 15 x 3 plate with adhesive clearance below intact insulation.
    translate([0,0,10-rear]) linear_extrude(rear+eps) rr(15+2*gap,15+2*gap,0.5);
    translate([0,0,10]) linear_extrude(20) rr(board.x+2*foam,board.y+2*foam,1.3);
    key(14.1) cylinder(h=3.9,d=13);
    // Continuous gasket channel, outside all four blind pilot bosses.
    translate([0,0,split-0.8]) linear_extrude(1) ring(1.65,1.15);
    corners(){
      translate([0,0,21.75]) cylinder(h=8,r=boss+gap);
      cylinder(h=23,d=2.4);
      cylinder(h=9.6-rear,d=4.6);
    }
    // Shallow shoulder drains discharge into the USB rebate only.
    for(s=[-1,1]) translate([s*5.5,32.8,23]) rotate([0,90, s>0 ? 21 : 159]) cylinder(h=13,d=1.6);
    translate([0,0,usb_z]){
      along_y(25,38) rr(13,7.6,2);
      along_y(34.7,38) rr(15.5,9.7,2);
    }
    // Blind mushroom seat independent of electronics cavity.
    translate([0,0,13.4]){
      along_y(30.8,38) circle(d=2.8);
      along_y(30.7,33.3) circle(d=4.6);
    }
    back() translate([0,-37,13]) cube([13,5,4.4],center=true);
  }
  key(12.85) cylinder(h=5.55,d=3.6);
  key(18.9) cylinder(h=0.65,d1=6,d2=4.9);
}
module optic_axis(){translate([0,window_y,0]) rotate([0,0,-19]) children();}
module face(mark){
  difference(){
    union(){
      intersection(){envelope();slab(split,31);}
      corners() translate([0,0,22]) cylinder(h=5.85,r=boss);
    }
    seam();
    corners() translate([0,0,21]) cylinder(h=7.6,d=1.65);
    translate([0,0,depth-0.32]) linear_extrude(1) ring(3.6,0.55);
    translate([0,0,depth-logo_depth]) linear_extrude(logo_depth+eps) {
      translate([0,16]) polygon([[-4,-3.8],[-4,3.8],[-3,3.8],[0,-0.65],[3,3.8],[4,3.8],
        [4,-3.8],[2.95,-3.8],[2.95,1.85],[0,-2.5],[-2.95,1.85],[-2.95,-3.8]]);
      translate([0,5]) polygon([[-4,-3.8],[-0.55,3.8],[0.55,3.8],[4,-3.8],[2.8,-3.8],[0,2.45],[-2.8,-3.8]]);
      translate([0,-6]) polygon([[-3,3.8],[-1.9,3.8],[-1.9,-2.75],[3,-2.75],[3,-3.8],[-3,-3.8]]);
    }
    translate([-17.25,12,28.5]) rotate([0,-90,0]) linear_extrude(3)
      resize([1.7,2.7]) text(mark,size=4,font="Arial:style=Bold",halign="center",valign="center");

    optic_axis() translate([0,0,26]) linear_extrude(6) rr(2.2,6.5,0.7);
  }
}
module optic(){
  optic_axis(){
    translate([0,0,27.5]) linear_extrude(2.5) rr(2.2-2*gap,6.5-2*gap,0.45);
    translate([0,0,26.8]) linear_extrude(0.8) rr(5,9,1);
    hull(){
      translate([0,0,26.85]) linear_extrude(0.1) rr(3.4,7.5,0.8);
      translate([0,0,25.75]) linear_extrude(0.1) rr(4.5,8,1);
    }
  }
}
// 3 waves, each with a 2.5 mm rise from the relaxed 5 mm strap clearance.
function wave(y)=3.75+1.25*cos(360*y/15);
module clip(){
  difference(){
    union(){
      hinge(pin+2*2.6,9.5);
      along_x(9.5) polygon([[20,-0.6],[28,0.25],[28,4.6],[20,2.5]]);
      along_x(18) polygon(concat([for(i=[-180:180]) [i/8,wave(i/8)]],
        [for(i=[180:-1:-180]) [i/8,wave(i/8)-3.1]]));
      // Longitudinal rails tie the two slotted spans to the hinge and socket.
      for(x=[-7,7]) translate([x,0,0]) along_x(2.6)
        offset(r=0.65) polygon([[-25,-1.7],[-16,-3],[0,-3.6],[16,-3],[22,-0.7],[22,1],[0,2],[-25,1]]);
      along_x(18) offset(r=0.8) polygon([[-33.2,-2.5],[-24,-2.5],[-21,0.6],[-21,1.4],[-33.2,1.4]]);
    }
    hinge(pin,16);
    for(y=[-10,10]) translate([0,y,-6]) linear_extrude(14) rr(4.8,15.5,2.3);
    // 0.5 mm pad rebate follows each crest.
    for(y=[-15,0,15]) translate([0,y,0]) along_x(15)
      polygon(concat([for(i=[-24:24]) [i/8,wave(i/8)-0.5]],[[3,6],[-3,6]]));
    translate([0,-30,-0.25]) cube([12,11,slot],center=true);
    latch_holes(2.3);
  }
}
module latch_holes(d){ for(x=[-3.5,3.5]) translate([x,-29,-6]) cylinder(h=12,d=d); }
module latch(){
  difference(){
    union(){
      along_x(11.5) offset(r=0.15) offset(delta=-0.15) polygon([
        [-24.75,-0.25-tongue/2],[-39.2,-0.25-tongue/2],[-39.2,11],[-37.7,13.4],[-37+snap,12.65],
        [-37+snap,11.05],[-37.4,11.05],[-37.4,-0.25+tongue/2],[-24.75,-0.25+tongue/2]]);
      along_x(11.5) offset(r=0.5) polygon([[-38.4,-0.15],[-42,-2.1],[-42,-3.1],[-38.4,-1.3]]);
    }
    latch_holes(2.3);
  }
}
module flap(){
  translate([0,0,usb_z]){
    along_y(34.7,36.3) rr(15,9.2,1.75);
    along_y(29.5,35) rr(12.5,7.1,1.75);
    for(y=[30.5,32.5]) along_y(y,y+0.65) rr(13.25,7.85,2.1);
    translate([8,0,0]) along_y(35.9,37.4) rr(5,6,1.4);
  }
  translate([0,0,13.4]){
    along_y(32,36.9) circle(d=2.35);
    translate([0,31.2,0]) rotate([-90,0,0]) cylinder(h=1.8,d1=2.3,d2=4.1);
    // U-shaped flexible tail gives removal travel without pulling the mushroom free.
    along_y(36,37.3) {
      hull(){circle(d=3.6); translate([-10,0]) circle(d=2.1);}
      hull(){translate([-10,0]) circle(d=2.1); translate([-11.5,2.4]) circle(d=2.1);}
      hull(){translate([-11.5,2.4]) circle(d=2.1); translate([-10,5.4]) circle(d=2.1);}
      hull(){translate([-10,5.4]) circle(d=2.1); translate([-5,5.4]) circle(d=2.1);}
    }
  }
}
if(part==0) shell();
else if(part==1) face("L");
else if(part==2) face("R");
else if(part==3) back() clip();
else if(part==4) flap();
else if(part==5) optic();
else if(part==6) back() latch();
else {shell(); face("L"); back() clip(); flap(); optic(); back() latch();}
