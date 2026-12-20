// Mo's Ski Coach - sensor capsule. All dimensions in mm.
// X = width, Y = length (origin in the middle), Z = depth (0 = strap side, 29 = front)
part = 3;  // bottom | top | usb_flap | assembly

// ---- outer shape
width = 38;
length = 90;
depth = 29;
r_bottom = 7;
y_bottom = -38;
r_top = 7;
x_top = 12;
y_top = 38;
edge_r = 3;
split_z = 26.4;
front_wall = 2.0;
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
cav_x = 27;
cav_y0 = -37.5;
cav_y1 = 37.5;
cav_z0 = 10.0;
cav_z1 = 27;
cav_r = 1;
cav_r_low = 1;

board_t = 13.9;
batt_t = 14;

// ---- tongue and groove
groove_inset = 2.0;
groove_w = 1.5;
groove_d = 1.8;
tongue_w = 1.2;
tongue_h = 1.5;

// ---- USB access and plug
usb_w = 13.0;
usb_h = 8.0;
usb_r = 2;
usb_z_center = 19.5;
flange_pocket_w = 15.4;
flange_pocket_h = 10.9;
flange_t = 1.6;
plug_w = 12.6;
plug_h = 7.6;
plug_l = 5.8;
flange_w = 15.0;
flange_h = 10.5;
oring_w = 1.8;
oring_d = 1.2;
oring_pos = 3.0;    // below the flange
cord_d = 1.5;
tether_d = 2.0;
tether_depth = 4.0; // blind hole: a through hole would cut the O-ring groove

// ---- LED window and logo

logo_depth = 0.45;
logo_h = 9;
logo_y = -16;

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
  hull() for (a = [0:15:90]) {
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

// diagonal bore through the solid corner below the cavity, 2 mm away from the outside
module tether_bore() {
  d = r_top - 2 - tether_d / 2;
  translate([x_top + d * cos(45), y_top + d * sin(45), 5]) rotate([0, 0, -45]) rotate([0, 90, 0])
    cylinder(d = tether_d, h = 40, center = true, $fn = 32);
}

// T001 drawing: 48 mm body, male connector received by the ATOM.
atom_l = 24;
tail_l = 48;
air = 1.5;
assert(cav_z1-cav_z0 >= max(board_t,batt_t)+2*air);
assert(cav_y1-cav_y0 >= atom_l+tail_l+2*air);
module seats() {
  // Short supports leave the air space open around the battery.
  for (x=[-10,10], y=[-32,-16,-6,28])
    translate([x,y,cav_z0+0.7]) cube([3,3,1.6],center=true);
  for (side=[-1,1], y=[-30,-17,-5,28])
    translate([side*13,y,16]) cube([1.4,3,10],center=true);
  for (x=[-9,9], side=[-1,1])
    translate([x,side*37,16]) cube([3,1.4,10],center=true);
}
module bottom() {
  seats();
  difference() {
    intersection() { body(); slab(-1, split_z); }
    cavity();
    channel();
    usb_bore();
    tether_bore();
    translate([0, 0, split_z - groove_d]) linear_extrude(groove_d + 1) ring(groove_inset, groove_w);
  }
}

module top() {
  for (x=[-10,10], y=[-32,-16,-6,28])
    translate([x,y,26.5]) cube([3,3,1.3],center=true);
  difference() {
    union() {
      intersection() { body(); slab(split_z, depth + 1); }
      translate([0, 0, split_z - tongue_h]) linear_extrude(tongue_h + 0.5)
        ring(groove_inset + (groove_w - tongue_w) / 2, tongue_w);
    }
    cavity();
    // Cover the button aperture externally with flexible sealing tape.
    translate([0, -3, cav_z1 - 1]) cylinder(d=10,h=6);
    translate([0, logo_y, depth - logo_depth]) rotate([0, 0, 90]) linear_extrude(2)
      text("Mo's", size = logo_h, font = "Liberation Sans:style=Bold", halign = "center", valign = "center", $fn = 24);
  }
}

// local frame: flange outer face at y = 0, body towards -y
module usb_flap() {
  difference() {
    union() {
      along_y(-flange_t, 0) rrect(flange_w, flange_h, usb_r);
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
else if (part == 2) rotate([-90, 0, 0]) usb_flap();
else { bottom(); top(); translate([0, length / 2, usb_z_center]) usb_flap(); }
