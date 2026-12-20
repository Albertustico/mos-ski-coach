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
chan_chamfer = 0.8;
rib_h = 0.4;
rib_w = 1.2;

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

logo_depth = 0.6;
logo_h = 7.8;
logo_y = 0;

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
  hull() for (a = [0:10:90]) {
    inset = edge_r * (1 - sin(a));
    z = edge_r * (1 - cos(a));
    translate([0, 0, z]) linear_extrude(eps) offset(delta = -inset) outline();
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

module channel() {
  difference() {
    union() {
      translate([-50, -chan_y / 2, chan_z0]) cube([100, chan_y, chan_z]);
      for (s = [-1, 1]) hull() {
        translate([s * (width / 2 - chan_chamfer), 0, chan_z0 + chan_z / 2]) cube([eps, chan_y, chan_z], center = true);
        translate([s * (width / 2 + eps), 0, chan_z0 + chan_z / 2])
          cube([eps, chan_y + 2 * chan_chamfer, chan_z + 2 * chan_chamfer], center = true);
      }
    }
    // clamp ribs along Y, across the pulling direction (X)
    for (x = [-9, 0, 9]) translate([x, 0, chan_z0]) rotate([90, 0, 0])
      linear_extrude(chan_y + 2, center = true) polygon([[-rib_w / 2, -1], [-rib_w / 2, 0], [-0.2, rib_h], [0.2, rib_h], [rib_w / 2, 0], [rib_w / 2, -1]]);
  }
}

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
// A narrower rear guide with two elongated relief slots and a rounded lead-in.
module strap_tab() {
  hull() for (x=[-8,8],y=[-38,-31],z=[1.6,3.8])
    translate([x,y,z]) sphere(r=1.5,$fn=32);
}
module strap_relief() {
  for (side=[-1,1]) translate([side*25,0,2]) cube([29,90,11.02],center=true);
  for (y=[-12,12]) translate([0,y,-1]) linear_extrude(4) rrect(4.5,16,2.2);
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
  strap_tab();
  seats();
  difference() {
    intersection() { body(); slab(-1, split_z); }
    cavity();
    channel();
    strap_relief();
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
    translate([0,logo_y,depth-logo_depth]) rotate([0,0,-90])
      linear_extrude(logo_depth+eps)
        resize([38,logo_h]) text("MORITZ",size=8,spacing=1.09,
          font="Arial:style=Bold",halign="center",valign="center",$fn=48);

    translate([10.6,17,depth-logo_depth]) linear_extrude(logo_depth+eps)
      text(mark,size=4.8,font="Arial:style=Bold",halign="center",valign="center",$fn=48);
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
