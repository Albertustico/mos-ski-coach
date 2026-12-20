// Mo's Ski Coach - sensor capsule. All dimensions in mm.
// X = width, Y = length (origin in the middle), Z = depth (0 = strap side, 30 = front)
part = 3;  // bottom | top | usb_flap | assembly

// ---- outer shape
width = 38;
length = 72;
depth = 30;
r_bottom = 12;
y_bottom = -24;
r_top = 12;
x_top = 7;
y_top = 24;
edge_r = 3.5;
split_z = 27.6;
front_wall = 2.4;
back_skin = 1.5;

// ---- strap channel
strap_w = 45;
strap_t = 5;
chan_y = 47.0;
chan_z = 6.0;
chan_z0 = 1.5;


// ---- cavity
bridge = 2.5;
cav_x = 28.6;
cav_y0 = -25.8;
cav_y1 = 25.8;
cav_z0 = 10.0;
cav_z1 = 27.6;
cav_r = 1;
cav_r_low = 1;

board_t = 13.5;


// ---- tongue and groove
groove_inset = 2.3;
groove_w = 1.5;
groove_d = 1.35;
tongue_w = 1.1;
tongue_h = 1.1;

// ---- USB access and plug
usb_w = 13.0;
usb_h = 7.6;
usb_r = 2;
usb_z_center = 21.9;
flange_pocket_w = 15.4;
flange_pocket_h = 9.9;
flange_t = 1.3;
plug_w = 12.6;
plug_h = 7.2;
plug_l = 5.8;
flange_w = 15.0;
flange_h = 9.5;
oring_w = 1.8;
oring_d = 1.2;
oring_pos = 3.0;    // below the flange
cord_d = 1.5;
tether_d = 2.0;
tether_depth = 3.4; // blind hole: a through hole would cut the O-ring groove

// ---- LED window and logo

logo_depth = 0.55;


$fn = 96;
eps = 0.01;

module outline() {
  hull() {
    for (s = [-1,1]) translate([s*x_top,y_bottom]) circle(r_bottom);
    for (s = [-1, 1]) translate([s * x_top, y_top]) circle(r_top);
  }
}

// convex outline: the edge radius is a hull over inset slices
module body() {
  hull() for (a = [0:360/$fn:90]) {
    inset = edge_r * (1 - sin(a));
    z = edge_r * (1 - cos(a));
    translate([0, 0, chan_z0+chan_z+z]) linear_extrude(eps) offset(delta = -inset) outline();
    translate([0, 0, depth - z - eps]) linear_extrude(eps) offset(delta = -inset) outline();
  }
}

module slab(z0, z1) { translate([-50, -50, z0]) cube([100, 100, z1 - z0]); }

module cavity_2d() {
  hull() for (s = [-1, 1]) {
    translate([s * (cav_x / 2 - cav_r_low), cav_y0 + cav_r_low]) circle(cav_r_low);
    translate([s * (cav_x / 2 - cav_r), cav_y1 - cav_r]) circle(cav_r);
  }
}
module cavity() { translate([0, 0, cav_z0]) linear_extrude(cav_z1 - cav_z0) cavity_2d(); }

module ring(inset, w) {
  difference() {
    offset(delta = -inset) outline();
    offset(delta = -inset - w) outline();
  }
}

module rrect(w, h, r) { offset(r) square([w - 2 * r, h - 2 * r], center = true); }

// extrude a (X, Z) profile along Y from y0 to y1
module along_y(y0, y1) { translate([0, y1, 0]) rotate([90, 0, 0]) linear_extrude(y1 - y0) children(); }

module usb_bore() {
  translate([0, 0, usb_z_center]) {
    along_y(cav_y1 - 0.5, length / 2 + 1) rrect(usb_w, usb_h, usb_r);
    along_y(length / 2 - flange_t, length / 2 + 1) rrect(flange_pocket_w, flange_pocket_h, usb_r);
  }
}

stick_l = 48;
stick_w = 25;
air = 1.5;
assert(cav_z1-cav_z0 >= board_t+2*air);
assert(cav_y1-cav_y0 >= stick_l+2*air);
module seats() {
  for (x=[-10,10], y=[-20,0,20])
    translate([x,y,cav_z0+0.7]) cube([3,3,1.6],center=true);
  for (side=[-1,1], y=[-21,0,21])
    translate([side*13.6,y,17]) cube([1.8,3,12],center=true);
  for (x=[-10,10], side=[-1,1])
    translate([x,side*25.1,17]) cube([3,1.8,12],center=true);
}
// Curved cantilever with a rolled toe. Clear strap envelope Y +/-22.5, Z 2..7.
module web(w,r) {
  rotate([90,0,90]) linear_extrude(w,center=true)
    offset(r=r) offset(delta=-r) polygon([[32,12],[32,1],[29,-2],[21,-2.8],
      [10,-4],[0,-4.4],[-10,-4],[-22,-2.8],[-29,-3.6],[-34,-7],
      [-36,-4],[-30,1],[-25,3.8],[-23,1.5],[-10,0],[0,-0.4],[10,0],
      [chan_y/2,chan_z0],[chan_y/2,12]]);
}
module strap_tab() {
  difference() {
    union() {
      web(18,1.45);
      // Raised saddle ribs with open triangular side windows
      for (y=[-14,11]) translate([0,y,0]) rotate([90,0,90])
        linear_extrude(17,center=true) difference() {
          offset(r=1) polygon([[-8,-2],[-3,-7],[3,-7],[8,-2]]);
          offset(r=0.6) polygon([[-3.4,-4.45],[-2,-5.7],[2,-5.7],[3.4,-4.45]]);
        }
      hull() {
        translate([0,27.8,7.6]) rotate([0,90,0]) cylinder(h=19,r=4.2,center=true);
        translate([0,27.8,10]) rotate([0,90,0]) cylinder(h=23,r=4.1,center=true);
      }
    }
    for (y=[-12,12]) translate([0,y,-10]) linear_extrude(14) rrect(5,19,2.4);
    for (x=[-6,6]) translate([x,0,-12]) linear_extrude(9.4) rrect(1.3,44,0.6);
  }
}
// PLUS2 display outward, USB toward +Y. Button C on +X.
// Integral diaphragm, raised pad and plunger. Fit-check on the actual stick.
power_y = 14.5;
power_z = 18.5;
skin = 0.8;
pin_tip = 12.85;
module button_axis(x) {
  translate([x,power_y,power_z]) rotate([0,90,0]) children();
}
module bottom() {
  button_axis(pin_tip) cylinder(h=width/2-skin-pin_tip+0.15,d=3.6);
  button_axis(17.25) cylinder(h=1.1,d1=3.6,d2=5);
  button_axis(18.9) cylinder(h=0.85,d1=6.4,d2=5.1);
  intersection() { strap_tab(); slab(-12,cav_z0-0.5); }
  seats();
  difference() {
    intersection() { body(); slab(-1, split_z); }
    cavity();
    // Shallow annular pivot detail, outside the electronics cavity.
    translate([-20,23,14.4]) rotate([0,90,0]) difference() {
      cylinder(h=2,d=4.6);
      cylinder(h=2.2,d=3.1);
    }
    usb_bore();
    button_axis(13.9) cylinder(h=width/2-skin-13.9,d=14);

    translate([0, 0, split_z - groove_d]) linear_extrude(groove_d + 1) ring(groove_inset, groove_w);
  }
}

module top(mark="L") {
  for (x=[-10,10], y=[-20,0,20])
    translate([x,y,26.75]) cube([3,3,2.5],center=true);
  difference() {
    union() {
      intersection() { body(); slab(split_z, depth + 1); }
      translate([0, 0, split_z - tongue_h]) linear_extrude(tongue_h + 0.5)
        ring(groove_inset + (groove_w - tongue_w) / 2, tongue_w);
    }
    // Perimeter reveal around a solid front. The type reads from +Y to -Y.
    translate([0,0,depth-0.42]) linear_extrude(1) ring(3.6,0.65);
    translate([0,0,depth-logo_depth]) linear_extrude(logo_depth+eps) {
      translate([0,12]) polygon([[-4,-3.8],[-4,3.8],[-3,3.8],[0,-0.65],[3,3.8],[4,3.8],
        [4,-3.8],[2.95,-3.8],[2.95,1.85],[0,-2.5],[-2.95,1.85],[-2.95,-3.8]]);
      polygon([[-4,-3.8],[-0.55,3.8],[0.55,3.8],[4,-3.8],[2.8,-3.8],[0,2.45],[-2.8,-3.8]]);
      translate([0,-12]) polygon([[-3,3.8],[-1.9,3.8],[-1.9,-2.75],[3,-2.75],[3,-3.8],[-3,-3.8]]);
    }
    translate([-17.25,12,28.5]) rotate([0,-90,0]) linear_extrude(3)
      resize([1.7,2.7]) text(mark,size=4,font="Arial:style=Bold",halign="center",valign="center");
    // Separate clear infill or optical insert required for black PA12.
    translate([0,23.3,split_z-1]) linear_extrude(5) rrect(11,1.45,0.7);
    translate([0,-23.25,split_z-1]) rotate([0,0,-19])
      linear_extrude(5) rrect(1.55,5.6,0.27);
    // Recesses for flanged light guides on the inside of the face.
    for (side=[-1,1]) translate([0,side*22.4,split_z-eps])
      linear_extrude(0.61) rrect(15,9,1.5);
  }
}

// local frame: flange outer face at y = 0, body towards -y
module usb_flap() {
  difference() {
    union() {
      hull() {
        along_y(-flange_t,-0.45) rrect(flange_w,flange_h,usb_r);
        along_y(-0.46,0) rrect(flange_w-0.9,flange_h-0.9,usb_r-0.45);
      }
      along_y(-flange_t - plug_l, -flange_t + eps) rrect(plug_w, plug_h, usb_r);
    }
    along_y(-flange_t - oring_pos - oring_w, -flange_t - oring_pos) difference() {
      square(50, center = true);
      rrect(plug_w - 2 * oring_d, plug_h - 2 * oring_d, usb_r - oring_d);
    }
    translate([4, eps, 0]) rotate([90, 0, 0]) cylinder(d = tether_d, h = tether_depth, $fn = 32);
  }
}

if (part == 0) bottom();
else if (part == 1) top();
else if (part == 4) top("R");
else if (part == 2) rotate([-90, 0, 0]) usb_flap();
else { bottom(); top(); translate([0, length / 2, usb_z_center]) usb_flap(); }
