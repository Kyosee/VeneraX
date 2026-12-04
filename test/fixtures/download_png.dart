import 'dart:convert';
import 'dart:typed_data';

// A real 32 x 32 PNG, large enough for the downloader's page validation.
Uint8List downloadPng() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAAA/klEQVR4nLXVCw+CIBDA'
  '8avs/TbzjX7/b9l2hYFywrlj+88Brf0GzEoAAJ4RSwCKFUC8fsA6Wn9gEycLSOJk'
  'AVvpHMBONDewl4sEDkLNAUeJPMBpaUoP/MCZUz1ZCQIuAZXEeihwpctnP2UAt0mZa'
  '3EUD7gbvewpFRt4YKkeeFsCsP5y2ECKX0vD6rnAS+8gxfFMSg8YQGYc0RfIXDX2dO'
  'EdDMDbrp6shAI5DeS6yhgPCewgByjwp6JwFQSUPqCkE9hBpXdQufID9SxQG0dU4dSM'
  '/R6MgMa+gy/Q6Dp8Sl7yALT4orWYB1A0oGhAGcnvoNM76LCFQE8AvXFEHU4/YIku7wji'
  '7Z4AAAAASUVORK5CYII=',
);
