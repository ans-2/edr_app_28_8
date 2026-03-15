import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // For Haptics
import 'package:printing/printing.dart'; 
import 'package:pdf/pdf.dart';

// ==============================================================================
// REGION 1: DATA MODELS
// ==============================================================================

enum ToolMode { pan, edit, calibrate, polygon, rectangle }
enum GroupType { area, grid, circPier, sqPier, circPierHollow }

class ShapeObject {
  List<Offset> points; 
  ShapeObject(this.points);

  // Deep copy for duplication
  ShapeObject.clone(ShapeObject source) : points = List.from(source.points);

  Rect get bounds {
    if (points.isEmpty) return Rect.zero;
    double minX = double.infinity, maxX = double.negativeInfinity;
    double minY = double.infinity, maxY = double.negativeInfinity;
    for (var p in points) {
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  Offset get center => bounds.center;

  // NEW: Point-in-Polygon Algorithm (Ray Casting)
  bool contains(Offset point) {
    if (points.isEmpty) return false;
    // Fast Bounding Box Check first
    if (!bounds.contains(point)) return false;

    int i, j = points.length - 1;
    bool oddNodes = false;

    for (i = 0; i < points.length; i++) {
      if ((points[i].dy < point.dy && points[j].dy >= point.dy || 
           points[j].dy < point.dy && points[i].dy >= point.dy) &&
          (points[i].dx <= point.dx || points[j].dx <= point.dx)) {
        if (points[i].dx + (point.dy - points[i].dy) / (points[j].dy - points[i].dy) * (points[j].dx - points[i].dx) < point.dx) {
          oddNodes = !oddNodes;
        }
      }
      j = i;
    }
    return oddNodes;
  }
}

class MeasurementGroup {
  String id;
  String name;
  GroupType type;
  Color color;
  
  List<ShapeObject> shapes = []; 
  int pageIndex; 

  // Properties
  double depth; // Used as Slab Thickness for Grids
  int gridRows;
  int gridCols;

  // Store relative positions (0.0 to 1.0) for draggable lines
  List<double> rowOffsets = [];
  List<double> colOffsets = [];

  double beamWidth;
  double beamDepth; // Total depth of the beam (including slab)
  double edgeThickness; 
  
  // State
  bool showDimensions; 

  int get quantity => shapes.isEmpty ? 0 : shapes.length;

  MeasurementGroup({
    required this.id,
    required this.name,
    required this.type,
    required this.color,
    required this.pageIndex, 
    this.depth = 0.15,
    this.gridRows = 2,
    this.gridCols = 2,
    this.beamWidth = 0.3,
    this.beamDepth = 0.6,
    this.edgeThickness = 0.3,
    this.showDimensions = false, 
  }) {
    _distributeRows();
    _distributeCols();
  }

  void _distributeRows() {
    rowOffsets = List.generate(gridRows, (i) => (i + 1) / (gridRows + 1));
  }

  void _distributeCols() {
    colOffsets = List.generate(gridCols, (i) => (i + 1) / (gridCols + 1));
  }
  
  void updateGridCounts(int rows, int cols) {
    gridRows = rows;
    gridCols = cols;
    _distributeRows();
    _distributeCols();
  }
}

// ==============================================================================
// REGION 2: MAIN SCREEN
// ==============================================================================

class MapperScreen extends StatefulWidget {
  const MapperScreen({super.key});
  static const String routeName = '/mapper';

  @override
  State<MapperScreen> createState() => _MapperScreenState();
}

class _MapperScreenState extends State<MapperScreen> {
  // --- STATE ---
  Uint8List? _fileBytes;
  bool _isPdf = false;
   
  Uint8List? _backgroundImageBytes;
  double _contentWidth = 1000;  
  double _contentHeight = 1000;
   
  int _currentPage = 1;
  int _totalPages = 0; 
  int _rotationTurns = 0; 
   
  final TransformationController _transformController = TransformationController();
  final TransformationController _3dTransformController = TransformationController();
   
  double _yaw = math.pi / 4;   
  double _pitch = math.pi / 4; 
  double _scale3D = 1.0; 

  List<MeasurementGroup> groups = [];
  String? activeGroupId;

  List<Offset> calibrationPoints = [];
  double? pixelsPerMeter;

  ToolMode _currentTool = ToolMode.pan;
  List<Offset> _activePolyPoints = [];
  Offset? _rectStart;
  Offset? _rectCurrent;
   
  List<Offset> _redoPolyPoints = [];

  // Editing State
  int? _dragGroupIndex;
  int? _dragShapeIndex;
  int? _dragVertexIndex; 
  Offset? _lastDragPos;

  // Grid Dragging State
  bool _isDraggingGrid = false;
  bool _isDraggingRow = true; // true = row, false = col
  int? _dragGridLineIndex;



  bool _isRightPanelVisible = false;
  bool _isTopPanelVisible = false; 
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _3dTransformController.value = Matrix4.identity();
    // Add listener to trigger repaint when zooming so handles stay constant size
    _transformController.addListener(_onZoomChanged);
  }

  @override
  void dispose() {
    _transformController.removeListener(_onZoomChanged);
    _transformController.dispose();
    _3dTransformController.dispose();
    super.dispose();
  }

  void _onZoomChanged() {
    setState(() {}); // Trigger repaint for dynamic handle sizing
  }

  // --- LOGIC METHODS ---

  Future<void> _renderPdfPage(int pageNumber) async {
    if (_fileBytes == null) return;
    setState(() => _isLoading = true);

    try {
      await for (final page in Printing.raster(_fileBytes!, pages: [pageNumber - 1], dpi: 150)) {
        final pngBytes = await page.toPng();
        if (mounted) {
          setState(() {
            _backgroundImageBytes = pngBytes;
            _contentWidth = page.width.toDouble();
            _contentHeight = page.height.toDouble();
            _currentPage = pageNumber;
            _isLoading = false;
            _resetZoomToFit();
          });
        }
        break; 
      }
    } catch (e) {
      debugPrint("PDF Render Error");
      if(mounted) setState(() => _isLoading = false);
    }
  }

  void _addNewGroup(GroupType type) {
    if (pixelsPerMeter == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Please calibrate the scale first"), duration: Duration(seconds: 1)));
      return;
    }

    setState(() {
      final id = DateTime.now().millisecondsSinceEpoch.toString();
      final count = groups.where((g) => g.type == type).length + 1;
      final colors = const [Colors.blue, Colors.red, Colors.green, Colors.orange, Colors.purple];
      final color = colors[groups.length % colors.length];

      String base = "Shape";
      if (type == GroupType.area) base = "Slab";
      if (type == GroupType.grid) base = "Grid";
      if (type == GroupType.circPier) base = "CircPier";
      if (type == GroupType.circPierHollow) base = "Ring";
      if (type == GroupType.sqPier) base = "SqPier";

      final newGroup = MeasurementGroup(
        id: id,
        name: '$base $count',
        type: type,
        color: color,
        pageIndex: _currentPage, 
      );

      groups.add(newGroup);
      activeGroupId = id;

      if (type == GroupType.area) {
        _setTool(ToolMode.polygon);
      } else {
        _setTool(ToolMode.rectangle);
      }
    });
  }

  void _removeGroup(String id) {
    if (groups.isEmpty) return; 
    setState(() {
      groups.removeWhere((g) => g.id == id);
      if (activeGroupId == id) activeGroupId = groups.isNotEmpty ? groups.last.id : null;
    });
  }

  MeasurementGroup? get _activeGroup {
    if (groups.isEmpty) return null;
    try {
      return groups.firstWhere((g) => g.id == activeGroupId);
    } catch (e) {
      return null;
    }
  }

  void _changeQuantity(MeasurementGroup group, int delta) {
    setState(() {
      if (delta > 0) {
        if (group.shapes.isNotEmpty) {
           ShapeObject lastShape = group.shapes.last;
           ShapeObject newShape = ShapeObject.clone(lastShape);
           double offset = 30.0 / _contentWidth;
           double offsetY = 30.0 / _contentHeight;
           
           for(int i=0; i<newShape.points.length; i++) {
             newShape.points[i] += Offset(offset, offsetY);
           }
           group.shapes.add(newShape);
        } else {
           ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Draw a shape first to increase quantity"), duration: Duration(seconds: 1)));
        }
      } else {
        if (group.shapes.length > 1) {
           group.shapes.removeLast();
        }
      }
    });
  }

  // Helper to calculate area in Meters Squared for any shape
  double _calculateShapeAreaM2(ShapeObject shape, MeasurementGroup group) {
    if (pixelsPerMeter == null) return 0.0;
    
    if (group.type == GroupType.circPier || group.type == GroupType.circPierHollow) {
        final rect = shape.bounds;
        double widthM = (rect.width * _contentWidth) / pixelsPerMeter!;
        double heightM = (rect.height * _contentHeight) / pixelsPerMeter!;
        double grossArea = math.pi * (widthM/2) * (heightM/2);
        
        if (group.type == GroupType.circPierHollow) {
            double rOuter = widthM / 2.0;
            double rInnerM = (rOuter - group.edgeThickness).clamp(0.0, double.infinity);
            double scaleRatio = rInnerM / rOuter;
            double innerArea = grossArea * (scaleRatio * scaleRatio);
            return grossArea - innerArea;
        }
        return grossArea;
    } 
    else {
        // Standard polygon/rect area
        double areaRel = 0.0;
        for (int i = 0; i < shape.points.length; i++) {
          int j = (i + 1) % shape.points.length;
          double x1 = shape.points[i].dx * _contentWidth;
          double y1 = shape.points[i].dy * _contentHeight;
          double x2 = shape.points[j].dx * _contentWidth;
          double y2 = shape.points[j].dy * _contentHeight;
          areaRel += x1 * y2;
          areaRel -= x2 * y1;
        }
        double areaPx = (areaRel / 2.0).abs();
        return areaPx / (pixelsPerMeter! * pixelsPerMeter!);
    }
  }

  double _calculateGroupMetric(MeasurementGroup group) {
    if (pixelsPerMeter == null) return 0.0;
    double totalMetric = 0.0;

    for (var shape in group.shapes) {
      if (group.type == GroupType.grid) {
          // Grid: Slab + Ribs - Intersections
          final rect = shape.bounds;
          double widthM = (rect.width * _contentWidth) / pixelsPerMeter!;
          double heightM = (rect.height * _contentHeight) / pixelsPerMeter!;
          
          double slabVol = (widthM * heightM) * group.depth;
          double ribHeight = (group.beamDepth - group.depth).clamp(0.0, double.infinity);
          double totalRibLen = (group.gridRows * widthM) + (group.gridCols * heightM);
          double ribsGrossVol = totalRibLen * group.beamWidth * ribHeight;
          double intersectionVol = (group.gridRows * group.gridCols) * (group.beamWidth * group.beamWidth) * ribHeight;
           
          totalMetric += slabVol + (ribsGrossVol - intersectionVol);
      } else {
        // Area, Piers, etc
        totalMetric += _calculateShapeAreaM2(shape, group) * group.depth;
      }
    }
    return totalMetric;
  }

  // REWRITTEN: Logic to Subtract Overlaps
  double _getTotalVolume() {
    if (pixelsPerMeter == null) return 0.0;
    double totalVolume = 0.0;

    // 1. Sum up all individual volumes (Additive)
    for (var g in groups) {
      totalVolume += _calculateGroupMetric(g);
    }

    // 2. Subtract Overlaps (Union Logic)
    // Iterate through "Containers" (Slabs/Grids)
    for (var containerGroup in groups.where((g) => g.type == GroupType.area || g.type == GroupType.grid)) {
        // Iterate through "Inserts" (Piers)
        for (var insertGroup in groups.where((g) => g.type == GroupType.circPier || g.type == GroupType.sqPier || g.type == GroupType.circPierHollow)) {
             
             // Check every shape against every shape
             for (var containerShape in containerGroup.shapes) {
                 for (var insertShape in insertGroup.shapes) {
                     // Hit Test: Is the Pier Center inside the Slab?
                     if (containerShape.contains(insertShape.center)) {
                         
                         // Calculate Overlap Volume
                         double insertArea = _calculateShapeAreaM2(insertShape, insertGroup);
                         
                         // Intersection Depth = min(SlabDepth, PierDepth)
                         // For Grid, we use the Base Slab Depth (containerGroup.depth) as the solid mass to subtract from.
                         double overlapDepth = math.min(containerGroup.depth, insertGroup.depth);
                         
                         // Subtract the intersection volume to avoid double counting
                         totalVolume -= (insertArea * overlapDepth);
                     }
                 }
             }
        }
    }

    return totalVolume;
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg'], withData: true);
    if (result == null || result.files.isEmpty) return;
      
    final f = result.files.first;
    final ext = (f.extension ?? '').toLowerCase();

    setState(() {
      _fileBytes = f.bytes;
      _isPdf = ext == 'pdf';
      _backgroundImageBytes = null;
      groups.clear();
      _currentPage = 1; 
      calibrationPoints.clear();
      pixelsPerMeter = null;
      _currentTool = ToolMode.pan;
      _rotationTurns = 0;
    });

    if (_isPdf && _fileBytes != null) {
      try {
        int count = 0;
        await for (final _ in Printing.raster(_fileBytes!, dpi: 8)) { count++; }
        setState(() => _totalPages = count > 0 ? count : 1);
        await _renderPdfPage(1);
      } catch (e) {
        setState(() => _totalPages = 1);
        await _renderPdfPage(1);
      }
    } else if (!_isPdf && _fileBytes != null) {
      setState(() => _totalPages = 1);
      try {
        ui.decodeImageFromList(_fileBytes!, (ui.Image image) {
           if (mounted) {
             setState(() {
                _backgroundImageBytes = _fileBytes;
                _contentWidth = image.width.toDouble();
                _contentHeight = image.height.toDouble();
                _resetZoomToFit();
             });
           }
           image.dispose();
        });
      } catch (e) {
        setState(() { _backgroundImageBytes = _fileBytes; _contentWidth = 1000; _contentHeight = 1000; });
      }
    }
  }

  void _resetFile() {
    setState(() {
      _fileBytes = null;
      _isPdf = false;
      _backgroundImageBytes = null;
      groups.clear();
      calibrationPoints.clear();
      pixelsPerMeter = null;
      _currentTool = ToolMode.pan;
      _rotationTurns = 0;
    });
  }

  void _setTool(ToolMode mode) {
    if (mode == ToolMode.calibrate) {
      setState(() {
        calibrationPoints.clear();
        _currentTool = mode;
      });
    } else if (mode == ToolMode.polygon) {
       // NEW: Auto-select/create Slab
       final active = _activeGroup;
       if (active == null || active.type != GroupType.area) {
           _addNewGroup(GroupType.area); // This will recursively call _setTool(polygon) after setting active group
           return;
       }
       setState(() => _currentTool = mode);
    } else {
      setState(() => _currentTool = mode);
    }
  }

  void _resetZoomToFit() {
    if (!mounted || _contentWidth == 0 || _contentHeight == 0) return;
    
    final size = MediaQuery.of(context).size;
    final double rightPanelW = _isRightPanelVisible ? 170.0 : 0.0;
    final double leftPanelW = 72.0;
    
    final double availW = size.width - leftPanelW - rightPanelW;
    // AppBar (kToolbarHeight usually 56) + Bottom padding (40)
    final double availH = size.height - kToolbarHeight - 40; 
    
    if (availW <= 0 || availH <= 0) return;
    
    double scaleX = availW / _contentWidth;
    double scaleY = availH / _contentHeight;
    double scale = math.min(scaleX, scaleY) * 0.95; // Fit with 5% margin
    
    // Reset any previous transformation (translation/scale) and apply new scale
    _transformController.value = Matrix4.identity()..scale(scale);
  }

  // --- INTERACTION & GESTURES ---

  void _handleTap(Offset localPoint) {
    double hitW = 30.0 / _contentWidth; 
    double hitH = 30.0 / _contentHeight;

    bool hitSomething = false;

    // 1. Check for hits on existing shapes (Selection, Edit, Delete)
    for (int g = 0; g < groups.length; g++) {
      if (groups[g].pageIndex != _currentPage) continue;
      
      for (int s = groups[g].shapes.length - 1; s >= 0; s--) {
        final shape = groups[g].shapes[s];
        final rect = shape.bounds;
        bool isSolidCircle = groups[g].type == GroupType.circPier;
        
        Offset targetDel = rect.topRight;
        Offset targetCenter = rect.center;

        if (isSolidCircle) {
           double yShiftUp = 20.0 / _contentHeight; 
           targetDel = Offset(rect.center.dx, rect.center.dy - yShiftUp);
        }
        
        if (_currentTool != ToolMode.rectangle && _currentTool != ToolMode.polygon) {
           if ((localPoint.dx - targetDel.dx).abs() < hitW * 2.0 && 
               (localPoint.dy - targetDel.dy).abs() < hitH * 2.0) {
              setState(() { groups[g].shapes.removeAt(s); });
              return; 
           }
        }

        if (_currentTool == ToolMode.edit || _currentTool == ToolMode.pan) {
           if ((localPoint.dx - targetCenter.dx).abs() < hitW*2 && 
               (localPoint.dy - targetCenter.dy).abs() < hitH*2) {
               _showEditDialog(groups[g], shape);
               hitSomething = true;
               return; 
           }
        }
      }
    }

    if (hitSomething) return; 

    // 2. Calibrate Mode
    if (_currentTool == ToolMode.calibrate) {
      setState(() {
        calibrationPoints.add(localPoint);
        if (calibrationPoints.length == 2) _finishCalibration();
      });
      return;
    } 
    
    // 3. Polygon Mode
    if (_currentTool == ToolMode.polygon) {
      final group = _activeGroup;
      if (group == null || group.type != GroupType.area) return;
      
      if (group.shapes.isNotEmpty) {
         ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Use Quantity (+/-) to duplicate or create a new group."), duration: Duration(milliseconds: 1500)));
         return;
      }
      
      setState(() {
        double relativeThreshold = 20.0 / _contentWidth; 
        if (_activePolyPoints.length > 2 && (_activePolyPoints.first - localPoint).distance < relativeThreshold) {
          group.shapes.add(ShapeObject([..._activePolyPoints]));
          _activePolyPoints.clear();
          _redoPolyPoints.clear();
          return;
        }
        _activePolyPoints.add(localPoint);
        _redoPolyPoints.clear();
      });
      return;
    }

    // 4. STAMP MODE
    final activeGroup = _activeGroup;
    if (activeGroup != null && activeGroup.shapes.isNotEmpty) {
      if (activeGroup.type == GroupType.circPier || 
          activeGroup.type == GroupType.circPierHollow || 
          activeGroup.type == GroupType.sqPier) {
          
          final templateShape = activeGroup.shapes.last;
          final bounds = templateShape.bounds;
          final halfW = bounds.width / 2.0;
          final halfH = bounds.height / 2.0;
          
          final newPoints = [
             Offset(localPoint.dx - halfW, localPoint.dy - halfH), 
             Offset(localPoint.dx + halfW, localPoint.dy - halfH),
             Offset(localPoint.dx + halfW, localPoint.dy + halfH),
             Offset(localPoint.dx - halfW, localPoint.dy + halfH),
          ];

          setState(() {
             activeGroup.shapes.add(ShapeObject(newPoints));
          });
      }
    }
  }

  void _onPanStart(DragStartDetails details) {
    if (_currentTool == ToolMode.edit) {
        final pt = _toRelative(details.localPosition);
        _dragGroupIndex = null;
        _dragShapeIndex = null;
        _dragVertexIndex = null;
        _isDraggingGrid = false; 

        _isDraggingGrid = false; 

        // Dynamic hit radius based on zoom level
        double currentScale = _transformController.value.getMaxScaleOnAxis();
        double hitRadiusPx = 40.0 / currentScale; // Target ~40px touch area 
        double hitRadius = hitRadiusPx / _contentWidth; 

        for(int g=0; g<groups.length; g++) {
           if (groups[g].pageIndex != _currentPage) continue;
           
           for(int s=0; s<groups[g].shapes.length; s++) {
              final shape = groups[g].shapes[s];
              
              for(int v=0; v<shape.points.length; v++) {
                 if ((shape.points[v] - pt).distance < hitRadius) {
                    _dragGroupIndex = g; _dragShapeIndex = s; _dragVertexIndex = v;
                    _lastDragPos = pt;
                    HapticFeedback.selectionClick(); // Haptic Feedback
                    return; 
                 }
              }

              if (groups[g].type == GroupType.grid) {
                final rect = shape.bounds;
                
                for(int r=0; r < groups[g].rowOffsets.length; r++) {
                  double relY = groups[g].rowOffsets[r];
                  Offset handlePos = Offset(rect.right, rect.top + rect.height * relY);
                  if ((handlePos - pt).distance < hitRadius) {
                    _dragGroupIndex = g; _dragShapeIndex = s; 
                    _isDraggingGrid = true; _isDraggingRow = true; _dragGridLineIndex = r;
                    HapticFeedback.selectionClick(); // Haptic Feedback
                    return;
                  }
                }

                for(int c=0; c < groups[g].colOffsets.length; c++) {
                  double relX = groups[g].colOffsets[c];
                  Offset handlePos = Offset(rect.left + rect.width * relX, rect.bottom);
                  if ((handlePos - pt).distance < hitRadius) {
                    _dragGroupIndex = g; _dragShapeIndex = s; 
                    _isDraggingGrid = true; _isDraggingRow = false; _dragGridLineIndex = c;
                    HapticFeedback.selectionClick(); // Haptic Feedback
                    return;
                  }
                }
              }

              if (shape.bounds.inflate(hitRadius/2).contains(pt)) {
                 _dragGroupIndex = g; _dragShapeIndex = s; _dragVertexIndex = null; 
                 _lastDragPos = pt;
                 HapticFeedback.selectionClick(); // Haptic Feedback
                 return;
              }
           }
        }
    }



    if (_currentTool == ToolMode.rectangle) {
       final active = _activeGroup;
       if (active != null && active.shapes.isNotEmpty) {
          if (active.type == GroupType.circPier || active.type == GroupType.circPierHollow || active.type == GroupType.sqPier) {
             return;
          }
          
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Use Quantity (+/-) to duplicate or create a new group."), duration: Duration(milliseconds: 1500)));
          return; 
       }

       setState(() {
         _rectStart = _toRelative(details.localPosition);
         _rectCurrent = _rectStart;
       });
    }
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_currentTool == ToolMode.edit && _dragGroupIndex != null && _dragShapeIndex != null) {
       final currPos = _toRelative(details.localPosition);
       
       if (_isDraggingGrid && _dragGridLineIndex != null) {
          setState(() {
            final group = groups[_dragGroupIndex!];
            final shape = group.shapes[_dragShapeIndex!];
            final rect = shape.bounds;

            if (_isDraggingRow) {
               double newRelY = (currPos.dy - rect.top) / rect.height;
               group.rowOffsets[_dragGridLineIndex!] = newRelY.clamp(0.01, 0.99);
            } else {
               double newRelX = (currPos.dx - rect.left) / rect.width;
               group.colOffsets[_dragGridLineIndex!] = newRelX.clamp(0.01, 0.99);
            }
          });
          return;
       }

       final delta = currPos - _lastDragPos!;
       setState(() {
          final group = groups[_dragGroupIndex!];
          final shape = group.shapes[_dragShapeIndex!];
          
          if (_dragVertexIndex != null) {
             // NEW: Corner Resizing Logic
             // If it's a Grid or Square Pier, we want to Resize the Bounds (keep it rectangular)
             // If it's an Area (Polygon), we just move the vertex (keep it flexible)
             
             if (group.type == GroupType.grid || group.type == GroupType.sqPier || 
                 group.type == GroupType.circPier || group.type == GroupType.circPierHollow) {
                // We assume points are stored as [TL, TR, BR, BL] or similar order from creation
                // We find the "Opposite" vertex to anchor the resize.
                // Since it's a rectangle with 4 points:
                // Vertex 0 (TL) <-> Vertex 2 (BR)
                // Vertex 1 (TR) <-> Vertex 3 (BL)
                
                int oppositeIndex = (_dragVertexIndex! + 2) % 4;
                if (shape.points.length > oppositeIndex) {
                   Offset anchor = shape.points[oppositeIndex];
                   Offset newDrag = currPos;
                   
                   // ROBUST RESIZE STRATEGY: Coordinate Mixing
                   // Instead of re-sorting bounds (which swaps indices), we update adjacent vertices
                   // based on the new drag position and the fixed anchor.
                   // This allows "flipping" while keeping the drag handle under the finger.
                   
                   int adj1 = (_dragVertexIndex! + 1) % 4;
                   int adj3 = (_dragVertexIndex! + 3) % 4;
                   
                   if (_dragVertexIndex! % 2 == 0) {
                      // Even Indices (0=TL, 2=BR)
                      shape.points[adj1] = Offset(anchor.dx, newDrag.dy);
                      shape.points[adj3] = Offset(newDrag.dx, anchor.dy);
                   } else {
                      // Odd Indices (1=TR, 3=BL)
                      shape.points[adj1] = Offset(newDrag.dx, anchor.dy);
                      shape.points[adj3] = Offset(anchor.dx, newDrag.dy);
                   }
                   shape.points[_dragVertexIndex!] = newDrag;
                }
             } else {
                // Polygon / Area - Move single vertex
                shape.points[_dragVertexIndex!] = currPos;
             }
          } else {
             for(int i=0; i<shape.points.length; i++) { shape.points[i] += delta; }
          }
          _lastDragPos = currPos;
       });
       return;
    }



    if (_currentTool == ToolMode.rectangle) {
      if (_rectStart == null) return;
      setState(() => _rectCurrent = _toRelative(details.localPosition));
    }
  }

  void _onPanEnd(DragEndDetails details) {
    if (_currentTool == ToolMode.edit) {
       _dragGroupIndex = null;
       return;
    }



    if (_currentTool == ToolMode.rectangle && _rectStart != null && _rectCurrent != null) {
      final activeGroup = _activeGroup;
      if (activeGroup != null) {
        List<Offset> newPoints = [];

        if (activeGroup.type == GroupType.circPier || activeGroup.type == GroupType.circPierHollow) {
          double dxPx = (_rectCurrent!.dx - _rectStart!.dx) * _contentWidth;
          double dyPx = (_rectCurrent!.dy - _rectStart!.dy) * _contentHeight;
          double radiusPx = math.sqrt(dxPx*dxPx + dyPx*dyPx);
           
          double rx = radiusPx / _contentWidth;
          double ry = radiusPx / _contentHeight;

          newPoints = [
            Offset(_rectStart!.dx - rx, _rectStart!.dy - ry), 
            Offset(_rectStart!.dx + rx, _rectStart!.dy - ry),
            Offset(_rectStart!.dx + rx, _rectStart!.dy + ry),
            Offset(_rectStart!.dx - rx, _rectStart!.dy + ry),
          ];
        } 
        else {
           newPoints = [
            _rectStart!,
            Offset(_rectCurrent!.dx, _rectStart!.dy),
            _rectCurrent!,
            Offset(_rectStart!.dx, _rectCurrent!.dy),
          ];
        }

        if ((_rectStart! - _rectCurrent!).distance > (5.0 / _contentWidth)) { 
          setState(() {
            activeGroup.shapes.add(ShapeObject(newPoints));
          });
        }
      }

      setState(() {
        _rectStart = null;
        _rectCurrent = null;
      });
    }
  }

  Offset _toRelative(Offset local) {
    return Offset(
      (local.dx / _contentWidth).clamp(0.0, 1.0), 
      (local.dy / _contentHeight).clamp(0.0, 1.0)
    );
  }

  void _undoPolygonPoint() {
    if (_activePolyPoints.isNotEmpty) {
      setState(() {
        _redoPolyPoints.add(_activePolyPoints.removeLast());
      });
    }
  }

  void _redoPolygonPoint() {
    if (_redoPolyPoints.isNotEmpty) {
      setState(() {
        _activePolyPoints.add(_redoPolyPoints.removeLast());
      });
    }
  }

  // --- UI DIALOGS ---

  void _showEditDialog(MeasurementGroup group, ShapeObject shape) {
    if (pixelsPerMeter == null) return;

    final rect = shape.bounds;
    double currentW = (rect.width * _contentWidth) / pixelsPerMeter!;
    double currentH = (rect.height * _contentHeight) / pixelsPerMeter!;
    double currentR = currentW / 2.0;

    bool isCircle = (group.type == GroupType.circPier || group.type == GroupType.circPierHollow);

    TextEditingController val1Ctrl = TextEditingController(text: isCircle ? currentR.toStringAsFixed(2) : currentW.toStringAsFixed(2));
    TextEditingController val2Ctrl = TextEditingController(text: currentH.toStringAsFixed(2));

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isCircle ? "Edit Radius" : "Edit Dimensions"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
             TextField(
               controller: val1Ctrl,
               keyboardType: TextInputType.number,
               decoration: InputDecoration(labelText: isCircle ? "Radius (m)" : "Width (m)"),
             ),
             if (!isCircle)
               TextField(
                 controller: val2Ctrl,
                 keyboardType: TextInputType.number,
                 decoration: const InputDecoration(labelText: "Height (m)"),
               ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () {
               double? v1 = double.tryParse(val1Ctrl.text);
               double? v2 = double.tryParse(val2Ctrl.text);
               
               if (v1 != null) {
                 setState(() {
                    Offset c = shape.bounds.center;
                    double newHalfW, newHalfH;

                    if (isCircle) {
                       double diameterM = v1 * 2;
                       double diameterPx = diameterM * pixelsPerMeter!;
                       newHalfW = (diameterPx / _contentWidth) / 2;
                       newHalfH = (diameterPx / _contentHeight) / 2;
                    } else {
                       if (v2 == null) return;
                       double wPx = v1 * pixelsPerMeter!;
                       double hPx = v2 * pixelsPerMeter!;
                       newHalfW = (wPx / _contentWidth) / 2;
                       newHalfH = (hPx / _contentHeight) / 2;
                    }

                    List<Offset> newPts = [
                       Offset(c.dx - newHalfW, c.dy - newHalfH),
                       Offset(c.dx + newHalfW, c.dy - newHalfH),
                       Offset(c.dx + newHalfW, c.dy + newHalfH),
                       Offset(c.dx - newHalfW, c.dy + newHalfH),
                    ];
                    
                    shape.points = newPts;
                 });
                 Navigator.pop(ctx);
               }
            }, 
            child: const Text("Update")
          )
        ],
      )
    );
  }

  // --- STYLE CONSTANTS ---
  static const Color kCard = Color(0xFF1F1F1F);
  static const Color kText = Colors.white;
  static const Color kTextMuted = Colors.white70;
  static const double kRadius = 12.0;

  void _finishCalibration() {
    double dx = (calibrationPoints[0].dx - calibrationPoints[1].dx) * _contentWidth;
    double dy = (calibrationPoints[0].dy - calibrationPoints[1].dy) * _contentHeight;
    double distPx = ui.Offset(dx, dy).distance;

    showDialog(context: context, builder: (ctx) {
      final controller = TextEditingController();
      return AlertDialog(
        backgroundColor: kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
        title: const Text("Set Scale", style: TextStyle(color: kText, fontWeight: FontWeight.w800)),
        content: TextField(
          controller: controller, 
          keyboardType: TextInputType.number,
          style: const TextStyle(color: kText),
          decoration: InputDecoration(
            labelText: "Real Distance (m)",
            labelStyle: const TextStyle(color: kTextMuted),
            hintText: "e.g. 5.0",
            hintStyle: const TextStyle(color: Colors.white38),
            filled: true,
            fillColor: const Color(0xFF171717),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Colors.white24),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Colors.white70),
            ),
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Cancel", style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () {
              final real = double.tryParse(controller.text);
              if (real != null && real > 0) {
                setState(() {
                  pixelsPerMeter = distPx / real; 
                  calibrationPoints.clear();
                  _currentTool = ToolMode.rectangle;
                });
                Navigator.pop(ctx);
              }
            }, 
            child: const Text("Set", style: TextStyle(fontWeight: FontWeight.bold))
          )
        ],
      );
    });
  }

  // --- UI BUILDING BLOCKS ---

  Widget _buildLeftNavButton(ToolMode mode, IconData icon, String label, {bool disabled = false}) {
    final isSelected = _currentTool == mode;
    return Opacity(
      opacity: disabled ? 0.3 : 1.0,
      child: IgnorePointer(
        ignoring: disabled,
        child: Column(
          children: [
            InkWell(
              onTap: () => _setTool(mode),
              borderRadius: BorderRadius.circular(30),
              child: Container(
                width: 45, height: 45,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected ? Colors.blue : Colors.black, 
                  border: Border.all(color: Colors.white, width: 1.5)
                ),
                child: Icon(icon, color: Colors.white, size: 22),
              ),
            ),
            const SizedBox(height: 4),
            Text(label, style: const TextStyle(fontSize: 11, color: Colors.white70)),
          ],
        ),
      ),
    );
  }

  Widget _buildPanelHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 16.0),
      child: Column(
        children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [_buildCircularButton(Icons.add, () => _addNewGroup(GroupType.area), "Slab"), _buildCircularButton(Icons.grid_on, () => _addNewGroup(GroupType.grid), "Grid")]),
          const SizedBox(height: 16),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
             _buildCircularButton(Icons.circle_outlined, () => _addNewGroup(GroupType.circPier), "CircPier"),
             _buildCircularButton(Icons.donut_large, () => _addNewGroup(GroupType.circPierHollow), "Ring"),
          ]),
          const SizedBox(height: 16),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [

          ]),
        ],
      ),
    );
  }

  Widget _buildCircularButton(IconData icon, VoidCallback onTap, String label) {
    return Column(children: [
        InkWell(
          onTap: onTap, borderRadius: BorderRadius.circular(30),
          child: Container(width: 45, height: 45, decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black, border: Border.all(color: Colors.white, width: 1.5)), child: Icon(icon, color: Colors.white, size: 22)),
        ),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.white70)),
    ]);
  }

  Widget _buildGroupList() {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final group = groups[index];
        final isActive = group.id == activeGroupId;
        
        double displayW = 0, displayH = 0, displayR = 0;
        if (group.shapes.isNotEmpty && pixelsPerMeter != null) {
           final bounds = group.shapes.first.bounds;
           displayW = (bounds.width * _contentWidth) / pixelsPerMeter!;
           displayH = (bounds.height * _contentHeight) / pixelsPerMeter!;
           displayR = displayW / 2.0;
        }

        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF222222), 
            border: Border.all(color: isActive ? Colors.cyanAccent.withOpacity(0.8) : Colors.white12, width: isActive ? 1.5 : 1),
            borderRadius: BorderRadius.circular(8),
            boxShadow: isActive ? [BoxShadow(color: Colors.cyanAccent.withOpacity(0.2), blurRadius: 5)] : [],
          ),
          child: InkWell(
            onTap: () => setState(() => activeGroupId = group.id),
            child: Padding(
              padding: const EdgeInsets.all(12.0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                      Container(width: 12, height: 12, decoration: BoxDecoration(color: group.color, shape: BoxShape.circle)),
                      const SizedBox(width: 8),
                      Expanded(child: Text("${group.name} (P${group.pageIndex})", style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white))),
                      InkWell(
                        onTap: () => setState(() => group.showDimensions = !group.showDimensions),
                        child: Icon(group.showDimensions ? Icons.visibility : Icons.visibility_off, size: 16, color: Colors.white70),
                      ),
                      const SizedBox(width: 10),
                      InkWell(onTap: () => _removeGroup(group.id), child: const Icon(Icons.close, size: 14, color: Colors.white38)),
                  ]),
                  const SizedBox(height: 10),
                   
                  _buildCompactInput(group.type == GroupType.grid ? "Slab D" : "Depth (m)", group.depth, (v) => setState(() => group.depth = v)),
                  const SizedBox(height: 8),

                  if (group.type == GroupType.circPier || group.type == GroupType.circPierHollow)
                      _buildCompactInput("Radius (m)", displayR, (v) => _updateGroupShapes(group, v*2, v*2)), 
                  if (group.type == GroupType.sqPier || group.type == GroupType.area) ...[
                      Row(children: [
                        Expanded(child: _buildCompactInput("W (m)", displayW, (v) => _updateGroupShapes(group, v, displayH))),
                        const SizedBox(width: 8),
                        Expanded(child: _buildCompactInput("H (m)", displayH, (v) => _updateGroupShapes(group, displayW, v))),
                      ]),
                  ],

                  const SizedBox(height: 8),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                        const Text("Qty:", style: TextStyle(color: Colors.white70, fontSize: 11)),
                        Container(
                          height: 24,
                          decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(4)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                onTap: () => _changeQuantity(group, -1),
                                child: const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text("-", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2),
                                child: Text("${group.shapes.length}", style: const TextStyle(color: Colors.white, fontSize: 12)),
                              ),
                              InkWell(
                                onTap: () => _changeQuantity(group, 1),
                                child: const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text("+", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                   
                  if (group.type == GroupType.circPierHollow)
                      Padding(padding: const EdgeInsets.only(top: 8), child: _buildCompactInput("Wall Thick (m)", group.edgeThickness, (v) => setState(() => group.edgeThickness = v))),
                      
                  if (group.type == GroupType.grid) ...[
                      const SizedBox(height: 8),
                      Row(children: [
                          Expanded(child: _buildCompactInput("Beam W", group.beamWidth, (v) => setState(() => group.beamWidth = v))),
                          const SizedBox(width: 8),
                          Expanded(child: _buildCompactInput("Beam D", group.beamDepth, (v) => setState(() => group.beamDepth = v))),
                      ]),
                      const SizedBox(height: 8),
                      Row(children: [
                          Expanded(child: _buildCompactInput("Rows", group.gridRows.toDouble(), (v) => setState(() => group.updateGridCounts(v.toInt(), group.gridCols)))), 
                          const SizedBox(width: 8), 
                          Expanded(child: _buildCompactInput("Cols", group.gridCols.toDouble(), (v) => setState(() => group.updateGridCounts(group.gridRows, v.toInt()))))
                      ]),
                  ],
                   
                  const SizedBox(height: 8),
                  Text("Vol: ${_calculateGroupMetric(group).toStringAsFixed(2)} m³", style: const TextStyle(fontSize: 11, color: Colors.white70, fontWeight: FontWeight.bold)),
              ]),
            ),
          ),
        );
      },
    );
  }

  void _updateGroupShapes(MeasurementGroup group, double wM, double hM) {
     if (pixelsPerMeter == null) return;
     double newWPx = wM * pixelsPerMeter!;
     double newHPx = hM * pixelsPerMeter!;
     
     double newWRel = newWPx / _contentWidth;
     double newHRel = newHPx / _contentHeight;
     
     setState(() {
       for(var s in group.shapes) {
          Offset c = s.bounds.center;
          s.points = [
            Offset(c.dx - newWRel/2, c.dy - newHRel/2),
            Offset(c.dx + newWRel/2, c.dy - newHRel/2),
            Offset(c.dx + newWRel/2, c.dy + newHRel/2),
            Offset(c.dx - newWRel/2, c.dy + newHRel/2),
          ];
       }
     });
  }

  Widget _buildCompactInput(String label, double val, Function(double) onChanged) {
    return SizedBox(height: 35, child: PropertyInput(
      label: label,
      value: val,
      onChanged: onChanged,
    ));
  }

  Widget _buildTotalFooter() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(color: Color(0xFF1A1A1A), border: Border(top: BorderSide(color: Colors.white10))),
      child: Center(child: Text("${_getTotalVolume().toStringAsFixed(2)} m³", style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white))),
    );
  }

  Widget _buildUnifiedViewer() {
    if (_backgroundImageBytes == null) return const SizedBox();

    return Stack(
      children: [
        InteractiveViewer(
          transformationController: _transformController,
          panEnabled: _currentTool == ToolMode.pan,
          scaleEnabled: true,
          minScale: 0.1,
          maxScale: 10.0,
          constrained: false, 
          boundaryMargin: const EdgeInsets.all(1000), 
          child: RotatedBox(
            quarterTurns: _rotationTurns,
            child: SizedBox(
              width: _contentWidth,
              height: _contentHeight,
              child: Stack(
                children: [
                  Container(
                    width: _contentWidth,
                    height: _contentHeight,
                    color: Colors.white, 
                    child: Image.memory(
                      _backgroundImageBytes!,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                   
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) => _handleTap(_toRelative(d.localPosition)),
                      onPanStart: _currentTool == ToolMode.pan ? null : _onPanStart,
                      onPanUpdate: _currentTool == ToolMode.pan ? null : _onPanUpdate,
                      onPanEnd: _currentTool == ToolMode.pan ? null : _onPanEnd,
                      child: CustomPaint(
                        painter: PlanPainter(
                          groups: groups,
                          activeGroupId: activeGroupId,
                          calibrationPoints: calibrationPoints,
                          activePolyPoints: _activePolyPoints,
                          rectStart: _rectStart,
                          rectCurrent: _rectCurrent,
                          currentPage: _currentPage, 
                          contentWidth: _contentWidth,
                          contentHeight: _contentHeight,
                          pixelsPerMeter: pixelsPerMeter,

                          showVertices: _currentTool == ToolMode.edit,
                          currentScale: _transformController.value.getMaxScaleOnAxis(), 
                          // Pass drag state for highlighting
                          draggingGridLineIndex: _isDraggingGrid ? _dragGridLineIndex : null,
                          isDraggingRow: _isDraggingRow,
                          draggingVertexIndex: _dragVertexIndex,
                          activeGroupIndex: _dragGroupIndex,
                          activeShapeIndex: _dragShapeIndex,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        if (_currentTool != ToolMode.polygon)
          Positioned(
            bottom: 30, right: 30,
            child: Column(
              children: [
                FloatingActionButton.small(
                  heroTag: "zoom_in",
                  backgroundColor: Colors.black54,
                  child: const Icon(Icons.add, color: Colors.white),
                  onPressed: () {
                    final matrix = _transformController.value.clone();
                    matrix.scale(1.2);
                    _transformController.value = matrix;
                  },
                ),
                const SizedBox(height: 10),
                FloatingActionButton.small(
                  heroTag: "zoom_out",
                  backgroundColor: Colors.black54,
                  child: const Icon(Icons.remove, color: Colors.white),
                  onPressed: () {
                    final matrix = _transformController.value.clone();
                    matrix.scale(0.8);
                    _transformController.value = matrix;
                  },
                ),
              ],
            ),
          ),

        if (_currentTool == ToolMode.polygon)
          Positioned(
            bottom: 30, right: 30,
            child: Row(
              children: [
                FloatingActionButton.small(
                  heroTag: "undo",
                  backgroundColor: Colors.black54,
                  onPressed: _activePolyPoints.isEmpty ? null : _undoPolygonPoint,
                  child: const Icon(Icons.undo, color: Colors.white),
                ),
                const SizedBox(width: 10),
                FloatingActionButton.small(
                  heroTag: "redo",
                  backgroundColor: Colors.black54,
                  onPressed: _redoPolyPoints.isEmpty ? null : _redoPolygonPoint,
                  child: const Icon(Icons.redo, color: Colors.white),
                ),
              ],
            ),
          ),

        if (_isPdf && _totalPages > 1)
          Positioned(
            bottom: 30, left: 0, right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(30)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(onTap: _currentPage > 1 ? () => _renderPdfPage(_currentPage - 1) : null, child: Icon(Icons.chevron_left, color: _currentPage > 1 ? Colors.white : Colors.white38, size: 20)),
                    const SizedBox(width: 12),
                    Text("$_currentPage / $_totalPages", style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)), 
                    const SizedBox(width: 12),
                    InkWell(onTap: _currentPage < _totalPages ? () => _renderPdfPage(_currentPage + 1) : null, child: Icon(Icons.chevron_right, color: _currentPage < _totalPages ? Colors.white : Colors.white38, size: 20)),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: const Text("Mapper"),
          centerTitle: false,
          backgroundColor: const Color(0xFF1A1A1A),
          foregroundColor: Colors.white,
          elevation: 0,
          actions: [
            IconButton(
              icon: const Icon(Icons.rotate_right, color: Colors.white),
              onPressed: () => setState(() => _rotationTurns = (_rotationTurns + 1) % 4),
              tooltip: "Rotate Drawing",
            ),
            IconButton(
              icon: Icon(_fileBytes == null ? Icons.upload_file : Icons.delete, 
                         color: _fileBytes == null ? Colors.white : Colors.redAccent),
              onPressed: _fileBytes == null ? _pickFile : _resetFile,
              tooltip: _fileBytes == null ? "Upload Plan" : "Clear Plan",
            ),
          ]),
      body: Padding(
        padding: const EdgeInsets.only(bottom: 40.0), 
        child: Row(children: [
          Container(
            width: 72,
            color: const Color(0xFF1A1A1A),
            child: Column(
              children: [
                const SizedBox(height: 16),
                _buildLeftNavButton(ToolMode.pan, Icons.open_with, "Pan"),
                const SizedBox(height: 16),
                _buildLeftNavButton(ToolMode.calibrate, Icons.straighten, "Scale"),
                const SizedBox(height: 16),
                _buildLeftNavButton(ToolMode.edit, Icons.near_me, "Edit", disabled: groups.isEmpty),
                const SizedBox(height: 16),
                _buildLeftNavButton(ToolMode.polygon, Icons.polyline, "Poly", disabled: pixelsPerMeter == null),
                const SizedBox(height: 16),
                _buildLeftNavButton(ToolMode.rectangle, Icons.crop_square, "Rect", disabled: pixelsPerMeter == null),
              ],
            ),
          ),
           
          const VerticalDivider(width: 1, thickness: 1, color: Colors.white24),

          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: _fileBytes == null
                    ? const Center(child: Text("Upload a PDF or Image to start", style: TextStyle(color: Colors.white54)))
                    : _isLoading 
                        ? const Center(child: CircularProgressIndicator())
                        : _buildUnifiedViewer(),
                ),

                AnimatedPositioned(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                  top: _isTopPanelVisible ? 0 : -320, 
                  left: 0, right: 0,
                  height: 300, 
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF222222),
                      border: Border(bottom: BorderSide(color: Colors.grey.shade800, width: 2)),
                      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 10, offset: Offset(0, 5))],
                    ),
                    child: ClipRect(
                      child: GestureDetector(
                        onScaleStart: (d) {},
                        onScaleUpdate: (d) {
                          setState(() {
                            if (d.pointerCount == 1) {
                              _yaw += d.focalPointDelta.dx * 0.01;
                              _pitch += d.focalPointDelta.dy * 0.01;
                              _pitch = _pitch.clamp(0.1, math.pi / 2.1); 
                            }
                            else if (d.pointerCount == 2) {
                              _scale3D = (_scale3D * d.scale).clamp(0.5, 3.0);
                            }
                          });
                        },
                        onDoubleTap: () {
                           setState(() {
                             _yaw = math.pi / 4;
                             _pitch = math.pi / 4;
                             _scale3D = 1.0;
                           });
                        },
                        child: Container(
                          color: Colors.transparent, 
                          child: SizedBox.expand(
                            child: CustomPaint(
                              painter: ThreeDPainter(
                                groups: groups, 
                                currentPage: _currentPage,
                                yaw: _yaw,
                                pitch: _pitch,
                                zoom: _scale3D,
                                contentRatio: _contentWidth/_contentHeight
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                  
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                  top: _isTopPanelVisible ? 300 : 0, 
                  left: MediaQuery.of(context).size.width / 2 - 25,
                  child: GestureDetector(
                    // onTap: () => setState(() => _isTopPanelVisible = !_isTopPanelVisible),
                    onTap: () {
                       ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("3D View Coming Soon!"), duration: Duration(milliseconds: 1000)));
                    },
                    child: Container(
                      width: 50,
                      height: 24,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1A1A1A),
                        borderRadius: const BorderRadius.only(bottomLeft: Radius.circular(8), bottomRight: Radius.circular(8)),
                        border: Border.all(color: Colors.grey.shade800),
                        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
                      ),
                      child: const Center(child: Text("3D", style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold))),
                    ),
                  ),
                ),



                Positioned(
                  right: 0,
                  top: MediaQuery.of(context).size.height / 2 - 40, 
                  child: GestureDetector(
                    onTap: () => setState(() => _isRightPanelVisible = !_isRightPanelVisible),
                    child: Container(
                      width: 24,
                      height: 50,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1A1A1A),
                        borderRadius: const BorderRadius.only(topLeft: Radius.circular(8), bottomLeft: Radius.circular(8)),
                        border: Border.all(color: Colors.grey.shade800),
                        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
                      ),
                      child: Icon(
                        _isRightPanelVisible ? Icons.arrow_forward_ios : Icons.arrow_back_ios, 
                        color: Colors.white, 
                        size: 14
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
           
          AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: _isRightPanelVisible ? 170 : 0,
              decoration: BoxDecoration(
                  color: const Color(0xFF1A1A1A),
                  border: Border(left: BorderSide(color: Colors.grey.shade900))),
              child: SingleChildScrollView( 
                scrollDirection: Axis.horizontal, 
                child: SizedBox(
                  width: 170, 
                  child: Column(children: [
                    _buildPanelHeader(),
                    Expanded(child: _buildGroupList()),
                    _buildTotalFooter()
                  ]),
                ),
              )),
        ]),
      ),
    );
  }
} 

// ==============================================================================
// REGION 7: PAINTERS
// ==============================================================================

class PlanPainter extends CustomPainter {
  final List<MeasurementGroup> groups;
  final String? activeGroupId;
  final List<Offset> calibrationPoints;
  final List<Offset> activePolyPoints;
  final Offset? rectStart;
  final Offset? rectCurrent;
  final int currentPage;
  final double contentWidth;
  final double contentHeight;
  final double? pixelsPerMeter;
  final bool showVertices;
  final double currentScale; 
  // Drag State for UI Highlighting
  final int? draggingGridLineIndex;
  final bool isDraggingRow;
  final int? draggingVertexIndex;
  final int? activeGroupIndex;
  final int? activeShapeIndex;

  PlanPainter({required this.groups, this.activeGroupId, required this.calibrationPoints, required this.activePolyPoints, this.rectStart, this.rectCurrent, required this.currentPage, required this.contentWidth, required this.contentHeight, this.pixelsPerMeter, this.showVertices = false, this.currentScale = 1.0, this.draggingGridLineIndex, this.isDraggingRow = true, this.draggingVertexIndex, this.activeGroupIndex, this.activeShapeIndex});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width, size.height);
    double strokeW = 2.0 / size.width;

    // Dynamic visual sizes
    double visualHandleRadius = (8.0 / size.width) / currentScale;
    double visualVertexRadius = (6.0 / size.width) / currentScale;
    double visualActiveRadius = (9.0 / size.width) / currentScale; // Larger when active

    final fillPaint = Paint()..style = PaintingStyle.fill..isAntiAlias = true;
    final borderPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = strokeW..isAntiAlias = true;
    final textPainter = TextPainter(textDirection: TextDirection.ltr);

    final deleteIconPaint = Paint()..color = Colors.red..strokeWidth = 2.0 / currentScale..style = PaintingStyle.stroke; 
    final pointPaint = Paint()..color = Colors.blue..strokeWidth = strokeW * 2..strokeCap = StrokeCap.round;
    
    // Premium Handle Paints
    final handleFillPaint = Paint()..color = Colors.white.withOpacity(0.9)..style = PaintingStyle.fill;
    final handleBorderPaint = Paint()..color = Colors.blueAccent..style = PaintingStyle.stroke..strokeWidth = 1.5 / size.width / currentScale;
    final activeHandleFillPaint = Paint()..color = Colors.cyanAccent..style = PaintingStyle.fill;
    final activeHandleBorderPaint = Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 2.0 / size.width / currentScale;
    final shadowPaint = Paint()..color = Colors.black.withOpacity(0.3)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);

    final linePaint = Paint()..color = Colors.blue..strokeWidth = strokeW..style = PaintingStyle.stroke;

    for (int g = 0; g < groups.length; g++) {
      final group = groups[g];
      if (group.pageIndex != currentPage) continue;

      final isSelected = group.id == activeGroupId;
      fillPaint.color = group.color.withOpacity(isSelected ? 0.3 : 0.15);
      borderPaint.color = group.color.withOpacity(isSelected ? 1.0 : 0.6);

      for (int s = 0; s < group.shapes.length; s++) {
        final shape = group.shapes[s];
        
        // Pass drag state to waffle grid
        bool isShapeActive = (g == activeGroupIndex && s == activeShapeIndex);
        
        if (group.type == GroupType.area) {
           final path = Path()..addPolygon(shape.points, true);
           canvas.drawPath(path, fillPaint);
           canvas.drawPath(path, borderPaint);
        } else if (group.type == GroupType.circPier || group.type == GroupType.circPierHollow) {
           // ... (Circle code remains mostly same, just standard drawing)
           if (group.type == GroupType.circPierHollow && pixelsPerMeter != null) {
              double thicknessPx = group.edgeThickness * pixelsPerMeter!;
              double tRelX = thicknessPx / contentWidth;
              double tRelY = thicknessPx / contentHeight;
              
              Rect innerRect = Rect.fromCenter(
                  center: shape.bounds.center,
                  width: shape.bounds.width - 2 * tRelX,
                  height: shape.bounds.height - 2 * tRelY
              );

              Path p = Path()
                ..addOval(shape.bounds)
                ..addOval(innerRect)
                ..fillType = PathFillType.evenOdd;
              canvas.drawPath(p, fillPaint);
              canvas.drawPath(p, borderPaint);
           } else {
              canvas.drawOval(shape.bounds, fillPaint);
              canvas.drawOval(shape.bounds, borderPaint);
           }
        } else {
           canvas.drawRect(shape.bounds, fillPaint);
           canvas.drawRect(shape.bounds, borderPaint);
           if (group.type == GroupType.grid && pixelsPerMeter != null) {
              _drawWaffleGrid(
                  canvas, shape.bounds, group, borderPaint, pixelsPerMeter!, 
                  contentWidth, isSelected && showVertices, 
                  activeHandleFillPaint, size, group.showDimensions, 
                  visualHandleRadius, 
                  isShapeActive ? draggingGridLineIndex : null, // Only pass index if this shape is active
                  isDraggingRow
              );
           }
        }

        // Draw Corner Handles (Vertices)
        if (showVertices && isSelected) {
           for (int i = 0; i < shape.points.length; i++) {
              Offset pt = shape.points[i];
              bool isActive = isShapeActive && draggingVertexIndex == i;
              double r = isActive ? visualActiveRadius : visualVertexRadius;
              
              // Shadow
              canvas.drawCircle(pt + Offset(1.0/size.width, 1.0/size.height), r, shadowPaint);
              // Fill
              canvas.drawCircle(pt, r, isActive ? activeHandleFillPaint : handleFillPaint);
              // Border
              canvas.drawCircle(pt, r, isActive ? activeHandleBorderPaint : handleBorderPaint);
           }
        }

        canvas.save();
        Offset center = shape.bounds.center;
        canvas.translate(center.dx, center.dy);
        canvas.scale(1 / size.width, 1 / size.height);
        
        bool isSolidCircle = group.type == GroupType.circPier;
        bool isHollowCircle = group.type == GroupType.circPierHollow;
        String qtySuffix = group.shapes.length > 1 ? " (x${group.shapes.length})" : "";
        
        if (isSolidCircle && pixelsPerMeter != null) {
           canvas.drawLine(const Offset(-4, -24), const Offset(4, -16), deleteIconPaint);
           canvas.drawLine(const Offset(4, -24), const Offset(-4, -16), deleteIconPaint);
           
           if (group.showDimensions) {
             double wM = (shape.bounds.width * contentWidth) / pixelsPerMeter!;
             double rM = wM / 2.0;
             double areaM = math.pi * rM * rM;
             String label = "R = ${rM.toStringAsFixed(2)} m\nA = ${areaM.toStringAsFixed(2)} m²$qtySuffix";
             
             textPainter.text = TextSpan(text: label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 10));
             textPainter.textAlign = TextAlign.center;
             textPainter.layout();
             
             Offset textPos = Offset(-textPainter.width / 2, 5);
             Rect bgRect = (textPos & Size(textPainter.width, textPainter.height)).inflate(4);
             RRect bgRRect = RRect.fromRectAndRadius(bgRect, const Radius.circular(4));
             canvas.drawRRect(bgRRect, Paint()..color = Colors.black.withOpacity(0.6));
             textPainter.paint(canvas, textPos);
           }
           
        } else {
           double halfW = (shape.bounds.width * size.width) / 2;
           double halfH = (shape.bounds.height * size.height) / 2;
           
           if (isHollowCircle) {
              Offset corner = Offset(halfW, -halfH);
              Offset xPos = corner + const Offset(15, -15); 
              canvas.drawLine(xPos + const Offset(-3, 3), xPos + const Offset(3, -3), deleteIconPaint);
              canvas.drawLine(xPos + const Offset(3, 3), xPos + const Offset(-3, -3), deleteIconPaint);
              
              if (pixelsPerMeter != null && group.showDimensions) {
                 double wM = (shape.bounds.width * contentWidth) / pixelsPerMeter!;
                 double rOuterM = wM / 2.0;
                 double rInnerM = (rOuterM - group.edgeThickness).clamp(0.0, rOuterM);
                 double areaM = math.pi * (rOuterM*rOuterM - rInnerM*rInnerM);
                 
                 String label = "R: ${rOuterM.toStringAsFixed(2)}m\nr: ${rInnerM.toStringAsFixed(2)}m\nA: ${areaM.toStringAsFixed(2)}m²$qtySuffix";
                 textPainter.text = TextSpan(text: label, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12));
                 textPainter.textAlign = TextAlign.left;
                 textPainter.layout();
                 Offset textPos = corner + const Offset(15, 0); 
                 Rect bgRect = (textPos & Size(textPainter.width, textPainter.height)).inflate(4);
                 RRect bgRRect = RRect.fromRectAndRadius(bgRect, const Radius.circular(4));
                 canvas.drawRRect(bgRRect, Paint()..color = Colors.white.withOpacity(0.8));
                 textPainter.paint(canvas, textPos);
              }
           } 
           else {
              Offset tr = Offset(halfW, -halfH);
              canvas.drawCircle(tr, 6, Paint()..color = Colors.white);
              canvas.drawLine(tr + const Offset(-3, -3), tr + const Offset(3, 3), deleteIconPaint);
              canvas.drawLine(tr + const Offset(3, -3), tr + const Offset(-3, 3), deleteIconPaint);
              
              if (pixelsPerMeter != null && group.type != GroupType.grid && group.showDimensions) {
                 double wM = (shape.bounds.width * contentWidth) / pixelsPerMeter!;
                 double hM = (shape.bounds.height * contentHeight) / pixelsPerMeter!;
                 double areaM = wM * hM;
                 String label = "L= ${wM.toStringAsFixed(2)}m\nW= ${hM.toStringAsFixed(2)}m\nA= ${areaM.toStringAsFixed(2)}m²$qtySuffix";
                 textPainter.text = TextSpan(text: label, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12));
                 textPainter.textAlign = TextAlign.center;
                 textPainter.layout();
                 Offset textPos = Offset(-textPainter.width / 2, -textPainter.height / 2);
                 Rect bgRect = (textPos & Size(textPainter.width, textPainter.height)).inflate(4);
                 canvas.drawRect(bgRect, Paint()..color = Colors.white.withOpacity(0.8));
                 textPainter.paint(canvas, textPos);
              }
           }
        }
        
        canvas.restore();
      }
    }
    
    if (rectStart != null && rectCurrent != null) {
       final activeGroup = groups.firstWhere((g) => g.id == activeGroupId, orElse: () => groups.first);
       final previewPaint = Paint()..color = activeGroup.color.withOpacity(0.3)..style = PaintingStyle.fill;
       final previewBorder = Paint()..color = activeGroup.color..strokeWidth = strokeW..style = PaintingStyle.stroke;

       if (activeGroup.type == GroupType.circPier || activeGroup.type == GroupType.circPierHollow) {
          double dxPx = (rectCurrent!.dx - rectStart!.dx) * contentWidth;
          double dyPx = (rectCurrent!.dy - rectStart!.dy) * contentHeight;
          double radiusPx = math.sqrt(dxPx*dxPx + dyPx*dyPx);
          
          double rx = radiusPx / contentWidth;
          double ry = radiusPx / contentHeight;

          Rect oval = Rect.fromCenter(center: rectStart!, width: rx*2, height: ry*2);
          canvas.drawOval(oval, previewPaint);
          canvas.drawOval(oval, previewBorder);
          canvas.drawLine(rectStart!, rectCurrent!, Paint()..color=Colors.white..strokeWidth=strokeW);
       } else {
          Rect rect = Rect.fromPoints(rectStart!, rectCurrent!);
          canvas.drawRect(rect, previewPaint);
          canvas.drawRect(rect, previewBorder);
       }
    }

    if (activePolyPoints.isNotEmpty) {
      for (int i = 0; i < activePolyPoints.length; i++) {
        canvas.drawCircle(activePolyPoints[i], 4.0 / size.width, pointPaint);
        if (i < activePolyPoints.length - 1) canvas.drawLine(activePolyPoints[i], activePolyPoints[i + 1], linePaint);
      }
    }

    if (calibrationPoints.isNotEmpty) {
      final cPaint = Paint()..color = Colors.red..strokeWidth = strokeW;
      for (var p in calibrationPoints) canvas.drawCircle(p, 4.0 / size.width, cPaint);
      if (calibrationPoints.length == 2) canvas.drawLine(calibrationPoints[0], calibrationPoints[1], cPaint);
    }
  }

  void _drawWaffleGrid(Canvas canvas, Rect rect, MeasurementGroup group, Paint borderPaint, double pixelsPerMeter, double contentWidth, bool drawHandles, Paint _, Size size, bool showText, double handleRadius, int? activeDragIndex, bool isDraggingRow) {
    double beamPx = (group.beamWidth * pixelsPerMeter) / contentWidth;
    final gridPaint = Paint()..color = borderPaint.color.withOpacity(0.4)..style = PaintingStyle.fill;
    // New Highlight Paint
    final activeLinePaint = Paint()..color = Colors.cyanAccent.withOpacity(0.6)..style = PaintingStyle.fill;
    
    // Handle Paints (re-create locally or pass them, but we want to match vertices)
    final handleFillPaint = Paint()..color = Colors.white.withOpacity(0.9)..style = PaintingStyle.fill;
    final handleBorderPaint = Paint()..color = Colors.orange..style = PaintingStyle.stroke..strokeWidth = 1.0 / size.width;
    final activeHandleFillPaint = Paint()..color = Colors.cyanAccent..style = PaintingStyle.fill;
    final shadowPaint = Paint()..color = Colors.black.withOpacity(0.3)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);

    final tracePaint = Paint()..color = Colors.white.withOpacity(0.5)..strokeWidth = 1.0/size.width..style = PaintingStyle.stroke;
    
    List<double> yPositions = [];
    yPositions.add(rect.top); 
    for (double relY in group.rowOffsets) {
       yPositions.add(rect.top + (rect.height * relY));
    }
    yPositions.add(rect.bottom); 

    List<double> xPositions = [];
    xPositions.add(rect.left); 
    for (double relX in group.colOffsets) {
       xPositions.add(rect.left + (rect.width * relX));
    }
    xPositions.add(rect.right); 

    for (int i = 1; i < yPositions.length - 1; i++) {
      double cy = yPositions[i];
      Rect r = Rect.fromCenter(center: Offset(rect.center.dx, cy), width: rect.width, height: beamPx);
      
      // Highlight dragged line
      bool isActive = (isDraggingRow && activeDragIndex == (i - 1));
      canvas.drawRect(r, isActive ? activeLinePaint : gridPaint);
      
      if (drawHandles) {
         Offset center = Offset(rect.right, cy);
         double rad = isActive ? handleRadius * 1.3 : handleRadius;
         // Shadow
         canvas.drawCircle(center + Offset(1.0/size.width, 1.0/size.height), rad, shadowPaint);
         // Fill & Border
         canvas.drawCircle(center, rad, isActive ? activeHandleFillPaint : handleFillPaint);
         canvas.drawCircle(center, rad, handleBorderPaint);
      }
    }
    for (int i = 1; i < xPositions.length - 1; i++) {
      double cx = xPositions[i];
      Rect r = Rect.fromCenter(center: Offset(cx, rect.center.dy), width: beamPx, height: rect.height);
      
      bool isActive = (!isDraggingRow && activeDragIndex == (i - 1));
      canvas.drawRect(r, isActive ? activeLinePaint : gridPaint);

      if (drawHandles) {
         Offset center = Offset(cx, rect.bottom);
         double rad = isActive ? handleRadius * 1.3 : handleRadius;
         canvas.drawCircle(center + Offset(1.0/size.width, 1.0/size.height), rad, shadowPaint);
         canvas.drawCircle(center, rad, isActive ? activeHandleFillPaint : handleFillPaint);
         canvas.drawCircle(center, rad, handleBorderPaint);
      }
    }

    if (showText && pixelsPerMeter > 0) {
       final textPainter = TextPainter(textDirection: TextDirection.ltr);
       
       for (int r = 0; r < yPositions.length - 1; r++) {
          double yStart = yPositions[r];
          double yEnd = yPositions[r+1];
          
          if (r > 0) yStart += (beamPx / 2); 
          if (r < yPositions.length - 2) yEnd -= (beamPx / 2); 
          
          for (int c = 0; c < xPositions.length - 1; c++) {
             double xStart = xPositions[c];
             double xEnd = xPositions[c+1];
             
             if (c > 0) xStart += (beamPx / 2);
             if (c < xPositions.length - 2) xEnd -= (beamPx / 2);
             
             Rect voidRect = Rect.fromLTRB(xStart, yStart, xEnd, yEnd);
             
             if (voidRect.width > 0 && voidRect.height > 0) {
                canvas.drawLine(voidRect.topLeft, voidRect.bottomRight, tracePaint);
                canvas.drawLine(voidRect.topRight, voidRect.bottomLeft, tracePaint);

                double wM = (voidRect.width * contentWidth) / pixelsPerMeter;
                double hM = (voidRect.height * contentHeight) / pixelsPerMeter;

                double area = wM * hM;
                String text = "L:${wM.toStringAsFixed(2)}\nW:${hM.toStringAsFixed(2)}\nA:${area.toStringAsFixed(2)}";
                
                textPainter.text = TextSpan(text: text, style: const TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.bold, shadows: [Shadow(blurRadius: 2, color: Colors.black)]));
                textPainter.textAlign = TextAlign.center;
                textPainter.layout();
                
                canvas.save();
                canvas.translate(voidRect.center.dx, voidRect.center.dy);
                
                double textScale = 1.0 / size.width; 
                canvas.scale(textScale, textScale);
                
                textPainter.paint(canvas, Offset(-textPainter.width/2, -textPainter.height/2));
                canvas.restore();
             }
          }
       }
    }
  }

  void _drawGridLines(Canvas canvas, Rect rect, MeasurementGroup group, Paint paint) {}

  @override
  bool shouldRepaint(covariant PlanPainter old) => true;
}

class ThreeDPainter extends CustomPainter {
  final List<MeasurementGroup> groups;
  final int currentPage;
  final double yaw;
  final double pitch;
  final double zoom;
  final double contentRatio;

  ThreeDPainter({required this.groups, required this.currentPage, required this.yaw, required this.pitch, required this.zoom, required this.contentRatio});

  @override
  void paint(Canvas canvas, Size size) {
    double drawScale = size.height * 0.7 * zoom; 
    canvas.translate(size.width / 2, size.height / 2); 
    canvas.scale(drawScale, drawScale); 

    Paint gridPaint = Paint()..color = Colors.white10..strokeWidth = 0.005;
    for(double i=0; i<=1.01; i+=0.1) {
       canvas.drawLine(_project(0, i, 0), _project(1, i, 0), gridPaint);
       canvas.drawLine(_project(i, 0, 0), _project(i, 1, 0), gridPaint);
    }

    final Paint paint = Paint()..style = PaintingStyle.fill;
    final Paint shade = Paint()..style = PaintingStyle.fill;
    final Paint darkShade = Paint()..style = PaintingStyle.fill;
    final Paint outline = Paint()..style = PaintingStyle.stroke..color = Colors.white30..strokeWidth = 0.002;

    for (var group in groups) {
      if (group.pageIndex != currentPage) continue;
      
      paint.color = group.color.withOpacity(1.0);
      shade.color = group.color.withOpacity(0.7); 
      darkShade.color = group.color.withOpacity(0.4); 
      double zDepth = group.depth * 0.2; 

      for (var shape in group.shapes) {
        if (shape.points.isEmpty) continue;
        
        if (group.type == GroupType.grid) {
           Rect r = shape.bounds;
           _drawPrism(canvas, r, 0, group.depth * 0.2, paint, shade, darkShade, outline);

           double beamWRel = 0.015; 
           double beamZ = group.beamDepth * 0.2;

           for (double relY in group.rowOffsets) {
              double cy = r.top + (r.height * relY);
              Rect beamRect = Rect.fromCenter(center: Offset(r.center.dx, cy), width: r.width, height: beamWRel);
              _drawPrism(canvas, beamRect, 0, beamZ, paint, shade, darkShade, outline);
           }

           for (double relX in group.colOffsets) {
              double cx = r.left + (r.width * relX);
              Rect beamRect = Rect.fromCenter(center: Offset(cx, r.center.dy), width: beamWRel, height: r.height);
              _drawPrism(canvas, beamRect, 0, beamZ, paint, shade, darkShade, outline);
           }

        } else if (group.type == GroupType.circPier || group.type == GroupType.circPierHollow) {
           Rect r = shape.bounds;
           double cx = r.center.dx; 
           double cy = r.center.dy;
           double rx = r.width / 2;
           double ry = r.height / 2;
           
           List<Offset> topCircle = [];
           List<Offset> botCircle = [];
           List<Offset> topInnerCircle = [];
           List<Offset> botInnerCircle = [];

           double rInnerX = rx * 0.8; 
           double rInnerY = ry * 0.8;

           for(int i=0; i<=32; i++) {
             double ang = (i / 32) * 2 * math.pi;
             topCircle.add(_project(cx + math.cos(ang) * rx, cy + math.sin(ang) * ry, 0));
             botCircle.add(_project(cx + math.cos(ang) * rx, cy + math.sin(ang) * ry, zDepth));
             
             if (group.type == GroupType.circPierHollow) {
                topInnerCircle.add(_project(cx + math.cos(ang) * rInnerX, cy + math.sin(ang) * rInnerY, 0));
                botInnerCircle.add(_project(cx + math.cos(ang) * rInnerX, cy + math.sin(ang) * rInnerY, zDepth));
             }
           }

           Path botPath = Path()..addPolygon(botCircle, true);
           if (group.type == GroupType.circPierHollow) {
              botPath.addPolygon(botInnerCircle, true);
              botPath.fillType = PathFillType.evenOdd;
           }
           canvas.drawPath(botPath, darkShade);

           Path sidePath = Path();
           for(int i=0; i<32; i++) {
             sidePath.moveTo(topCircle[i].dx, topCircle[i].dy);
             sidePath.lineTo(botCircle[i].dx, botCircle[i].dy);
             sidePath.lineTo(botCircle[i+1].dx, botCircle[i+1].dy);
             sidePath.lineTo(topCircle[i+1].dx, topCircle[i+1].dy);
           }
           canvas.drawPath(sidePath, shade);
           
           if (group.type == GroupType.circPierHollow) {
              Path innerSidePath = Path();
              for(int i=0; i<32; i++) {
                innerSidePath.moveTo(topInnerCircle[i].dx, topInnerCircle[i].dy);
                innerSidePath.lineTo(botInnerCircle[i].dx, botInnerCircle[i].dy);
                innerSidePath.lineTo(botInnerCircle[i+1].dx, botInnerCircle[i+1].dy);
                innerSidePath.lineTo(topInnerCircle[i+1].dx, topInnerCircle[i+1].dy);
              }
              canvas.drawPath(innerSidePath, shade); 
           }

           Path topPath = Path()..addPolygon(topCircle, true);
           if (group.type == GroupType.circPierHollow) {
              topPath.addPolygon(topInnerCircle, true);
              topPath.fillType = PathFillType.evenOdd;
           }
           canvas.drawPath(topPath, paint);
           canvas.drawPath(topPath, outline);

        } else {
          _drawPrism(canvas, shape.bounds, 0, zDepth, paint, shade, darkShade, outline);
        }
      }
    }
  }

  void _drawPrism(Canvas canvas, Rect r, double zStart, double zEnd, Paint paint, Paint shade, Paint darkShade, Paint outline) {
      List<Offset> pts = [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];
      List<Offset> topVerts = [];
      List<Offset> botVerts = [];

      for(var p in pts) {
        topVerts.add(_project(p.dx, p.dy, zStart));        
        botVerts.add(_project(p.dx, p.dy, zEnd));   
      }

      Path botPath = Path()..addPolygon(botVerts, true);
      canvas.drawPath(botPath, darkShade);

      for(int i=0; i<topVerts.length; i++) {
         int next = (i + 1) % topVerts.length;
         Path wall = Path();
         wall.moveTo(topVerts[i].dx, topVerts[i].dy);
         wall.lineTo(botVerts[i].dx, botVerts[i].dy);
         wall.lineTo(botVerts[next].dx, botVerts[next].dy);
         wall.lineTo(topVerts[next].dx, topVerts[next].dy);
         wall.close();
         canvas.drawPath(wall, shade);
         canvas.drawPath(wall, outline); 
      }

      Path topPath = Path()..addPolygon(topVerts, true);
      canvas.drawPath(topPath, paint);
      canvas.drawPath(topPath, outline);
  }

  Offset _project(double x, double y, double z) {
    double nx = (x - 0.5) * contentRatio;
    double ny = y - 0.5;
    double nz = z; 
    double x1 = nx * math.cos(yaw) - nz * math.sin(yaw);
    double z1 = nx * math.sin(yaw) + nz * math.cos(yaw);
    double y2 = ny * math.cos(pitch) - z1 * math.sin(pitch);
    return Offset(x1, y2);
  }

  @override
  bool shouldRepaint(covariant ThreeDPainter old) => true;
}

class PropertyInput extends StatefulWidget {
  final String label;
  final double value;
  final Function(double) onChanged;

  const PropertyInput({super.key, required this.label, required this.value, required this.onChanged});

  @override
  State<PropertyInput> createState() => _PropertyInputState();
}

class _PropertyInputState extends State<PropertyInput> {
  late TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value.toString());
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant PropertyInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focusNode.hasFocus) {
       // Only update text from outside if not focused, to avoid fighting the user
       // Check if value actually changed to avoid cursor jumps if we did solve the focus issue
       String strVal = widget.value.toString();
       if (_controller.text != strVal) {
          // Check for floating point equivalence mostly
          double? current = double.tryParse(_controller.text);
          if (current == null || (current - widget.value).abs() > 0.0001) {
             _controller.text = strVal; 
          }
       }
    }
  }

  void _onFocusChange() {
    if (!_focusNode.hasFocus) {
       // On blur, reset to actual value if invalid? Or just leave it?
       // Let's reset to ensure consistency
       _controller.text = widget.value.toString();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: _controller,
      focusNode: _focusNode,
      keyboardType: TextInputType.number,
      style: const TextStyle(fontSize: 11, color: Colors.white),
      decoration: InputDecoration(
        labelText: widget.label,
        labelStyle: const TextStyle(fontSize: 9, color: Colors.white54),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
        filled: true,
        fillColor: Colors.black38,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Colors.white12)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Colors.cyanAccent)),
      ),
      onChanged: (v) {
        final d = double.tryParse(v);
        if (d != null) {
          widget.onChanged(d);
        }
      },
    );
  }
}