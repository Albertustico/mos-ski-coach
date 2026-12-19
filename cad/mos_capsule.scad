// Mo's Ski Coach - sensor capsule. All dimensions in mm.
// X = width, Y = length (origin in the middle), Z = depth (0 = strap side, 28 = front)
part = "assembly";  // bottom | top | usb_flap | assembly

// ---- outer shape
width = 36;
length = 74;
depth = 28.0;
r_bottom = 18;      // round lower end, centre (0, -19)
y_bottom = -19;
r_top = 10;         // upper corners, centres (+-8, 27)
x_top = 8;
y_top = 27;
edge_r = 3;
split_z = 20;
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
cav_x = 28;
cav_y0 = -27;
cav_y1 = 29;
cav_z0 = 10.0;
cav_z1 = 26.0;
cav_r = 1;
cav_r_low = 6;      // lower corners: R1 would break through into the glue groove
foam_t = 0.5;
board_t = 7.2;
batt_t = 7.8;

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
usb_z_center = 13.6;
flange_pocket_w = 15.4;
flange_pocket_h = 10.9;
flange_t = 1.6;
plug_w = 12.6;
plug_h = 7.6;
plug_l = 6.4;
flange_w = 15.0;
flange_h = 10.5;
oring_w = 1.8;
oring_d = 1.2;
oring_pos = 3.0;    // below the flange
cord_d = 1.5;
tether_d = 2.0;
tether_depth = 4.0; // blind hole: a through hole would cut the O-ring groove

// ---- LED window and logo
led_xy = [-8, -14];
led_d = 1.2;
logo_depth = 0.6;
logo_h = 9;
logo_y = 18;

$fn = 96;
eps = 0.01;

module outline() {
  hull() {
    translate([0, y_bottom]) circle(r_bottom);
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

module bottom() {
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
  difference() {
    union() {
      intersection() { body(); slab(split_z, depth + 1); }
      translate([0, 0, split_z - tongue_h]) linear_extrude(tongue_h + 0.5)
        ring(groove_inset + (groove_w - tongue_w) / 2, tongue_w);
    }
    cavity();
    translate([led_xy[0], led_xy[1], cav_z1 - 1]) cylinder(d = led_d, h = 10, $fn = 32);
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

if (part == "bottom") bottom();
else if (part == "top") top();
else if (part == "usb_flap") rotate([-90, 0, 0]) usb_flap();
else { bottom(); top(); translate([0, length / 2, usb_z_center]) usb_flap(); }
