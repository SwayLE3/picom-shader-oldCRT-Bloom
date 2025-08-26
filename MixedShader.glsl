#version 430
#define PI 3.1415926538
uniform float opacity;
uniform float time;

uniform float sc_freq = 0.2; // Frequency for the scanlines
uniform float sc_intensity = 0.6; // Intensity of the scanline effect
uniform bool grid = false; // Whether to also apply scanlines to x axis or not
uniform int distortion_offset = 2; // Pixel offset for red/blue distortion
uniform int downscale_factor = 2; // How many pixels make an actual "pixel" (or block)
uniform float sph_distance = 500; // Distance from the theoretical sphere for curvature
uniform float curvature = 1.5; // How much the window should "curve"
uniform float shadow_cutoff = 1; // How "early" the shadow starts affecting pixels
uniform int shadow_intensity = 1; // Intensity level of the shadow effect (from 1 to 5)

vec4 outside_color = vec4(0, 0, 0, opacity); // Color for outside of window
float flash_speed = 0; // Speed of flashing effect, set to 0 to deactivate
float flash_intensity = 0.8; // Intensity of flashing effect

uniform float cutoff = 0.55; // Brightness value considered as "bright" pixel
uniform float light_brightness = 1; // Scaling for bloom brightness
uniform float base_brightness = 1.2; // Scaling for bright pixels

uniform float kernel2[7][7] = {
{ 0.0051, 0.0094, 0.0135, 0.0153, 0.0135, 0.0094, 0.0051 },
{ 0.0094, 0.0173, 0.0250, 0.0282, 0.0250, 0.0173, 0.0094 },
{ 0.0135, 0.0250, 0.0361, 0.0407, 0.0361, 0.0250, 0.0135 },
{ 0.0153, 0.0282, 0.0407, 0.0461, 0.0407, 0.0282, 0.0153 },
{ 0.0135, 0.0250, 0.0361, 0.0407, 0.0361, 0.0250, 0.0135 },
{ 0.0094, 0.0173, 0.0250, 0.0282, 0.0250, 0.0173, 0.0094 },
{ 0.0051, 0.0094, 0.0135, 0.0153, 0.0135, 0.0094, 0.0051 },
};

float blur_kernel[7][7] = kernel2;

in vec2 texcoord;
uniform sampler2D tex;

ivec2 window_size = textureSize(tex, 0);
ivec2 window_center = ivec2(window_size.x/2, window_size.y/2);
float radius = (window_size.x/curvature);
int flash = int(round(flash_speed*time/(10000/window_size.y))) % window_size.y;

vec4 default_post_processing(vec4 c);

vec4 darken_color(vec4 color, vec2 coords)
{
    if (shadow_intensity == 0) {
        return color;
    }

    vec2 distances_from_center = abs(window_center - coords);
    float brightness = 1;
    brightness *= -pow((distances_from_center.y/window_center.y)*shadow_cutoff, 
                       (5/shadow_intensity)*2)+1;
    brightness *= -pow((distances_from_center.x/window_center.x)*shadow_cutoff, 
                       (5/shadow_intensity)*2)+1;
    color.xyz *= brightness;

    return color;
}

ivec2 curve_coords_spheric(vec2 coords)
{
    coords -= window_center;
    vec2 curved_coords; 

    vec3 projection_coords3d = vec3(coords.x, coords.y, 
                                    sqrt(pow(radius+sph_distance,2)-
                                         pow(coords.x,2)-
                                         pow(coords.y,2)));

    projection_coords3d *= ((radius+sph_distance)/projection_coords3d.z);
    curved_coords = projection_coords3d.xy;
    curved_coords += window_center;

    return ivec2(curved_coords);
}

vec4 get_pixel(vec2 coords)
{
    if (coords.x >= window_size.x-1 || coords.y >= window_size.y-1 || 
        coords.x <= 0 || coords.y <= 0) {
        return outside_color;
    }
    vec4 color = texelFetch(tex, ivec2(coords), 0);
    return default_post_processing(color);
}

vec4 get_block_color(vec2 coords)
{
    if (downscale_factor < 2) {
        return get_pixel(coords);
    }

    ivec2 relative_position;
    relative_position.xy = ivec2(coords).xy % downscale_factor;

    vec4 average = vec4(0, 0, 0, 0);
    for (int i = 0; i < downscale_factor; i++) {
        for (int j = 0; j < downscale_factor; j++) {
            average.xyzw += get_pixel(vec2(coords.x + i - relative_position.x,
                                          coords.y + j - relative_position.y));
        }
    }
    average /= pow(downscale_factor, 2);

    return average;
}

float get_brightness(vec4 color)
{
    return (color.x + color.y + color.z) / 3;
}

vec4 apply_bloom_effect(vec2 coords)
{
    vec4 total = vec4(0);
    int radius = int(floor(blur_kernel[0].length() / 2));

    for (int y = -radius; y <= radius; y++) {
        for (int x = -radius; x <= radius; x++) {
            vec4 c = texelFetch(tex, ivec2(coords.x + x, coords.y + y), 0);
            c = default_post_processing(c);

            if (get_brightness(c) < cutoff) {
                c = vec4(0);
            }

            c *= blur_kernel[x + radius][y + radius];
            c.xyz *= light_brightness;
            total.xyzw += c;
        }
    }

    return total;
}

vec4 window_shader() {
    
    vec2 curved_coords = curve_coords_spheric(texcoord);

    vec4 c = get_block_color(curved_coords);
    
    vec4 c_right = get_block_color(vec2(curved_coords.x + distortion_offset, curved_coords.y));
    vec4 c_left = get_block_color(vec2(curved_coords.x - distortion_offset, curved_coords.y));
    c = vec4(c_left.x, c.y, c_right.z, c.w);

    c.xyz *= sin(2*PI*sc_freq*(texcoord).y)/(2/sc_intensity) + 1 - sc_intensity/2;

    if (grid == true) {
        c.xyz *= sin(2*PI*sc_freq*(texcoord).x)/(2/sc_intensity) + 1 - sc_intensity/2;
    }
    
    if (curved_coords.y >= flash-(window_size.y/10) && curved_coords.y <= flash) {
        c.xyz *= flash_intensity*(pow(((flash-curved_coords.y)/(window_size.y/10))-1,2)
                                                  + 1/flash_intensity); 
    }

    c = darken_color(c, curved_coords);

    vec4 bloom_effect = apply_bloom_effect(curved_coords);
    
    vec4 base_pixel = texelFetch(tex, ivec2(curved_coords), 0);
    if (get_brightness(base_pixel) >= cutoff) {
        base_pixel.xyz = min(base_pixel.xyz * base_brightness, vec3(1.0));
    }

    c.xyzw = 1 - (1 - bloom_effect.xyzw) * (1 - c.xyzw);
    
    return c;
}
