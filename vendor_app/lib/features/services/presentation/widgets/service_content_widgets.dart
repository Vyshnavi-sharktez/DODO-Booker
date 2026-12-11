import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/constants/app_colors.dart';

const kVendorContentBucket = 'vendor-requests';

// ── Section header ──────────────────────────────────────────────────────────

class ServiceSectionHeader extends StatelessWidget {
  const ServiceSectionHeader({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
  });
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary),
        ),
      ],
    );
  }
}

// ── Editable text list ──────────────────────────────────────────────────────

class ServiceEditableItemList extends StatefulWidget {
  const ServiceEditableItemList({
    super.key,
    required this.items,
    required this.onChanged,
    required this.addLabel,
    required this.vendorId,
  });
  final List<Map<String, dynamic>> items;
  final ValueChanged<List<Map<String, dynamic>>> onChanged;
  final String addLabel;
  final String vendorId;

  @override
  State<ServiceEditableItemList> createState() =>
      _ServiceEditableItemListState();
}

class _ServiceEditableItemListState extends State<ServiceEditableItemList> {
  late List<Map<String, dynamic>> _items;

  @override
  void initState() {
    super.initState();
    _items = List.from(widget.items);
  }

  @override
  void didUpdateWidget(ServiceEditableItemList old) {
    super.didUpdateWidget(old);
    if (old.items != widget.items) _items = List.from(widget.items);
  }

  void _delete(int i) {
    setState(() => _items.removeAt(i));
    widget.onChanged(List.from(_items));
  }

  void _openAdd() {
    final ctrl = TextEditingController();
    String imgUrl = '';
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Dialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: SizedBox(
            width: 400,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Add Item',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'Item name *',
                      isDense: true,
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ServiceImageUploadField(
                    label: 'Image (optional)',
                    url: imgUrl,
                    vendorId: widget.vendorId,
                    onChanged: (url) => setDlg(() => imgUrl = url),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 4),
                      FilledButton(
                        style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact),
                        onPressed: () {
                          final v = ctrl.text.trim();
                          if (v.isEmpty) return;
                          setState(() => _items.add({
                                'name': v,
                                'image_url': imgUrl.isEmpty ? null : imgUrl,
                              }));
                          widget.onChanged(List.from(_items));
                          Navigator.of(ctx).pop();
                        },
                        child: const Text('Add',
                            style: TextStyle(fontSize: 13)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openEdit(int i) {
    final item = _items[i];
    final ctrl = TextEditingController(text: item['name'] as String? ?? '');
    String imgUrl = (item['image_url'] as String?) ?? '';
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Dialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: SizedBox(
            width: 400,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Edit Item',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'Item name *',
                      isDense: true,
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ServiceImageUploadField(
                    label: 'Image (optional)',
                    url: imgUrl,
                    vendorId: widget.vendorId,
                    onChanged: (url) => setDlg(() => imgUrl = url),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 4),
                      FilledButton(
                        style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact),
                        onPressed: () {
                          final v = ctrl.text.trim();
                          if (v.isEmpty) return;
                          setState(() => _items[i] = {
                                'name': v,
                                'image_url': imgUrl.isEmpty ? null : imgUrl,
                              });
                          widget.onChanged(List.from(_items));
                          Navigator.of(ctx).pop();
                        },
                        child: const Text('Save',
                            style: TextStyle(fontSize: 13)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_items.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('No items yet.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          ),
        if (_items.isNotEmpty)
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: _items.length,
            onReorder: (oldIdx, newIdx) {
              if (newIdx > oldIdx) newIdx--;
              setState(() {
                final item = _items.removeAt(oldIdx);
                _items.insert(newIdx, item);
              });
              widget.onChanged(List.from(_items));
            },
            proxyDecorator: (child, _, _) => Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(6),
                child: child),
            itemBuilder: (_, i) {
              final item = _items[i];
              final name = item['name'] as String? ?? '';
              final imgUrl = item['image_url'] as String?;
              final hasImage = imgUrl != null && imgUrl.isNotEmpty;
              return Container(
                key: ValueKey('item_$i'),
                margin: const EdgeInsets.only(bottom: 4),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    ReorderableDragStartListener(
                      index: i,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Icon(Icons.drag_handle_rounded,
                            size: 16, color: AppColors.textSecondary),
                      ),
                    ),
                    if (hasImage)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Image.network(imgUrl!, width: 32, height: 32,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const SizedBox(width: 32, height: 32)),
                        ),
                      ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(name,
                            style: const TextStyle(fontSize: 13)),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_outlined,
                          size: 14, color: AppColors.textSecondary),
                      onPressed: () => _openEdit(i),
                      tooltip: 'Edit',
                      padding: const EdgeInsets.all(8),
                      constraints: const BoxConstraints(),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded,
                          size: 14, color: AppColors.error),
                      onPressed: () => _delete(i),
                      tooltip: 'Remove',
                      padding: const EdgeInsets.all(8),
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              );
            },
          ),
        TextButton.icon(
          onPressed: _openAdd,
          icon: const Icon(Icons.add_rounded, size: 14),
          label: Text(widget.addLabel, style: const TextStyle(fontSize: 12)),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.accent,
            padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
          ),
        ),
      ],
    );
  }
}

// ── Before & After image pair editor ────────────────────────────────────────

class ServiceBeforeAfterEditor extends StatefulWidget {
  const ServiceBeforeAfterEditor({
    super.key,
    required this.pairs,
    required this.vendorId,
    required this.onChanged,
  });
  final List<Map<String, String>> pairs;
  final String vendorId;
  final ValueChanged<List<Map<String, String>>> onChanged;

  @override
  State<ServiceBeforeAfterEditor> createState() =>
      _ServiceBeforeAfterEditorState();
}

class _ServiceBeforeAfterEditorState extends State<ServiceBeforeAfterEditor> {
  late List<Map<String, String>> _pairs;

  @override
  void initState() {
    super.initState();
    _pairs = widget.pairs.map((p) => Map<String, String>.from(p)).toList();
  }

  @override
  void didUpdateWidget(ServiceBeforeAfterEditor old) {
    super.didUpdateWidget(old);
    if (old.pairs != widget.pairs) {
      _pairs =
          widget.pairs.map((p) => Map<String, String>.from(p)).toList();
    }
  }

  void _addPair() {
    setState(() => _pairs.add({'before_url': '', 'after_url': ''}));
    widget.onChanged(List.from(_pairs));
  }

  void _deletePair(int i) {
    setState(() => _pairs.removeAt(i));
    widget.onChanged(List.from(_pairs));
  }

  void _setUrl(int i, String key, String url) {
    setState(() => _pairs[i] = Map.from(_pairs[i])..[key] = url);
    widget.onChanged(List.from(_pairs));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_pairs.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('No pairs yet.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          ),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: _pairs.length,
          onReorder: (oldIdx, newIdx) {
            if (newIdx > oldIdx) newIdx--;
            setState(() {
              final pair = _pairs.removeAt(oldIdx);
              _pairs.insert(newIdx, pair);
            });
            widget.onChanged(List.from(_pairs));
          },
          proxyDecorator: (child, _, _) => Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(8),
              child: child),
          itemBuilder: (_, i) {
            final pair = _pairs[i];
            return Container(
              key: ValueKey('pair_$i'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ReorderableDragStartListener(
                        index: i,
                        child: const Icon(Icons.drag_handle_rounded,
                            size: 16, color: AppColors.textSecondary),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Pair ${i + 1}',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close_rounded,
                            size: 14, color: AppColors.error),
                        onPressed: () => _deletePair(i),
                        tooltip: 'Remove pair',
                        padding: const EdgeInsets.all(4),
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: ServiceImageUploadField(
                          label: 'Before',
                          url: pair['before_url'] ?? '',
                          vendorId: widget.vendorId,
                          onChanged: (url) => _setUrl(i, 'before_url', url),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ServiceImageUploadField(
                          label: 'After',
                          url: pair['after_url'] ?? '',
                          vendorId: widget.vendorId,
                          onChanged: (url) => _setUrl(i, 'after_url', url),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
        TextButton.icon(
          onPressed: _addPair,
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 14),
          label: const Text('Add Before/After Pair',
              style: TextStyle(fontSize: 12)),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.accent,
            padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
          ),
        ),
      ],
    );
  }
}

// ── Image upload field ───────────────────────────────────────────────────────

class ServiceImageUploadField extends StatefulWidget {
  const ServiceImageUploadField({
    super.key,
    required this.label,
    required this.url,
    required this.vendorId,
    required this.onChanged,
  });
  final String label;
  final String url;
  final String vendorId;
  final ValueChanged<String> onChanged;

  @override
  State<ServiceImageUploadField> createState() =>
      _ServiceImageUploadFieldState();
}

class _ServiceImageUploadFieldState extends State<ServiceImageUploadField> {
  bool _uploading = false;

  Future<void> _pick() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    final bytes = file.bytes;
    if (bytes == null) return;

    if (bytes.length > 300 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Image too large. Maximum size is 300 KB.'),
        ));
      }
      return;
    }

    final ext = (file.extension ?? 'jpg').toLowerCase();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final path =
        '${widget.vendorId}/content/$ts.${file.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_')}';
    setState(() => _uploading = true);
    try {
      final mime = const {
            'jpg': 'image/jpeg',
            'jpeg': 'image/jpeg',
            'png': 'image/png',
            'gif': 'image/gif',
            'webp': 'image/webp',
          }[ext] ??
          'image/jpeg';
      await Supabase.instance.client.storage
          .from(kVendorContentBucket)
          .uploadBinary(path, bytes,
              fileOptions: FileOptions(contentType: mime, upsert: true));
      final url = Supabase.instance.client.storage
          .from(kVendorContentBucket)
          .getPublicUrl(path);
      if (mounted) {
        setState(() => _uploading = false);
        widget.onChanged(url);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Upload failed: $e'),
          backgroundColor: AppColors.error,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = widget.url.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary),
        ),
        const SizedBox(height: 6),
        if (hasImage)
          Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.network(
                  widget.url,
                  height: 90,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    height: 90,
                    decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.broken_image_outlined,
                        color: AppColors.textSecondary),
                  ),
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: GestureDetector(
                  onTap: () => widget.onChanged(''),
                  child: Container(
                    decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.all(4),
                    child: const Icon(Icons.close_rounded,
                        size: 12, color: Colors.white),
                  ),
                ),
              ),
              Positioned(
                bottom: 4,
                right: 4,
                child: GestureDetector(
                  onTap: _uploading ? null : _pick,
                  child: Container(
                    decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.all(4),
                    child: const Icon(Icons.edit_rounded,
                        size: 12, color: Colors.white),
                  ),
                ),
              ),
            ],
          )
        else
          GestureDetector(
            onTap: _uploading ? null : _pick,
            child: Container(
              height: 90,
              width: double.infinity,
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppColors.border),
              ),
              child: _uploading
                  ? const Center(
                      child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: AppColors.accent)))
                  : const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.upload_rounded,
                            size: 20, color: AppColors.textSecondary),
                        SizedBox(height: 4),
                        Text('Upload',
                            style: TextStyle(
                                fontSize: 11,
                                color: AppColors.textSecondary)),
                      ],
                    ),
            ),
          ),
      ],
    );
  }
}
