import 'package:floor/floor.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

@entity
class Session {
  @PrimaryKey(autoGenerate: true)
  final int? id;
  final String title;
  final Model model;

  Session({this.id, required this.title, required this.model});

  Session copyWith({int? id, String? title, Model? model}) {
    return Session(
      id: id ?? this.id,
      title: title ?? this.title,
      model: model ?? this.model,
    );
  }
}

@JsonEnum(valueField: "value")
enum Model {
  gpt4("gpt-4"),
  gpt3_5Turbo("gpt-3.5-turbo"),
  ;

  const Model(this.value);
  final String value;
}
