import 'dart:io';

import 'package:flutter/material.dart';

import '../../../models/entities.dart';

class PhotoGrid extends StatelessWidget {
  final List<PhotoEntity> photos;
  final ValueChanged<PhotoEntity> onTap;
  const PhotoGrid({super.key, required this.photos, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
      ),
      itemCount: photos.length,
      itemBuilder: (context, index) {
        final photo = photos[index];
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => onTap(photo),
              child: Image.file(File(photo.filePath), fit: BoxFit.cover),
            ),
          ),
        );
      },
    );
  }
}
