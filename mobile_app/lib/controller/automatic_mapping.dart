const automaticMappingButtons = {
  'range_drive': 1,
  'range_reverse': 2,
  'horn': 3,
  'left_indicator': 4,
  'right_indicator': 5,
  'headlights': 6,
  'parking_brake': 7,
  'cruise_control': 8,
  'camera': 9,
  'range_neutral': 10,
  'high_beams': 11,
  'hazards': 12,
  'wipers': 13,
  'engine': 14,
};

const automaticMapping = <String, Object>{
  'automatic': true,
  'axes': _automaticAxes,
  'buttons': automaticMappingButtons,
};

const _automaticAxes = {
  'steering': 'X',
  'accelerator': 'Y',
  'brake': 'Z',
  'clutch': null,
};

const automaticPanMapping = <String, Object>{
  'automatic': true,
  'axes': _automaticAxes,
  'buttons': {
    ...automaticMappingButtons,
    'camera_left': 15,
    'camera_right': 16,
  },
};
